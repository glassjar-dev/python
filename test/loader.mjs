#!/usr/bin/env node
// A dynamic loader for WASI modules, in the role ld.so plays on Linux.
//
// It runs a position-independent main program together with the shared
// libraries it names, all in one memory and one function table, and it
// provides dlopen/dlsym so the program can pull in more libraries while it
// runs. The module format is the WebAssembly tool-conventions "dylink.0"
// one that `clang -shared` and `wasm-ld -pie` emit.
//
// The program may instead be an ordinary fixed-address one that contains its
// libraries (see ../runtime/link.sh): it exports its symbols, memory,
// function table and stack pointer, and names the libraries it contains in a
// "provides" custom section. Only what it dlopens is position-independent.
//
//   node loader.mjs [--trace] [--dir /guest=/host] [--env NAME=value] program.wasm [program args...]

import fs from 'node:fs';
import path from 'node:path';
import { WASI } from 'node:wasi';
import { ffiHost } from './ffi-host.mjs';

const PAGE = 65536;
const STACK_SIZE = Number(process.env.LOADER_STACK ?? 1 << 20);
const BINDING_WEAK = 1;

// Entry points of a single module, not symbols other modules may bind to.
const PRIVATE_EXPORTS = new Set([
  '_start',
  '_initialize',
  '__wasm_call_ctors',
  '__wasm_apply_data_relocs',
]);

const alignUp = (value, alignment) => Math.ceil(value / alignment) * alignment;

/** The smallest memory, in pages, the module's memory import accepts (0 if it imports none). */
function memoryImportMinimum(bytes) {
  let at = 8;
  const leb = () => {
    let result = 0;
    let shift = 0;
    let byte;
    do {
      byte = bytes[at++];
      result |= (byte & 0x7f) << shift;
      shift += 7;
    } while (byte & 0x80);
    return result >>> 0;
  };
  while (at < bytes.length) {
    const id = bytes[at++];
    const end = leb() + at;
    if (id !== 2) {
      at = end;
      continue;
    }
    for (let count = leb(); count > 0; count--) {
      for (let names = 0; names < 2; names++) {
        const length = leb(); // module name, then field name
        at += length;
      }
      const kind = bytes[at++];
      if (kind === 0) leb();
      else if (kind === 1) {
        at++;
        if (bytes[at++] & 1) leb();
        leb();
      } else if (kind === 2) {
        at++; // limits flags
        return leb();
      } else if (kind === 3) at += 2;
      else if (kind === 4) {
        at++;
        leb();
      }
    }
    return 0;
  }
  return 0;
}

/** Reads the "dylink.0" section: what the module needs from its loader. */
function parseDylink(module, name) {
  const [section] = WebAssembly.Module.customSections(module, 'dylink.0');
  if (!section) throw new Error(`${name} has no dylink.0 section (not built as -shared or -pie)`);
  const bytes = new Uint8Array(section);
  const text = new TextDecoder();
  let at = 0;
  const leb = () => {
    let result = 0;
    let shift = 0;
    let byte;
    do {
      byte = bytes[at++];
      result |= (byte & 0x7f) << shift;
      shift += 7;
    } while (byte & 0x80);
    return result >>> 0;
  };
  const string = () => {
    const length = leb();
    at += length;
    return text.decode(bytes.subarray(at - length, at));
  };

  const info = { memorySize: 0, memoryAlign: 1, tableSize: 0, needed: [], weakImports: new Set() };
  while (at < bytes.length) {
    const kind = bytes[at++];
    const end = leb() + at;
    if (kind === 1) {
      info.memorySize = leb();
      info.memoryAlign = 2 ** leb();
      info.tableSize = leb();
    } else if (kind === 2) {
      for (let count = leb(); count > 0; count--) info.needed.push(string());
    } else if (kind === 4) {
      for (let count = leb(); count > 0; count--) {
        string();
        const field = string();
        if (leb() & BINDING_WEAK) info.weakImports.add(field);
      }
    }
    at = end;
  }
  return info;
}

/** The handle dlopen(NULL) returns: dlsym on it searches every loaded library. */
const WHOLE_PROGRAM = -1;

class Loader {
  /** Every loaded library by file name; a library's handle is its index + 1. */
  libraries = new Map();
  handles = [];
  /** Symbol name -> the library that defines it. The first definition wins. */
  definers = new Map();
  /** Addresses the loader itself defines, such as the heap bounds. */
  loaderSymbols = new Map();
  /** "GOT.mem.name" / "GOT.func.name" -> the global every importer shares. */
  got = new Map();
  unresolvedGot = [];
  /** Function -> its slot in the shared table, so one function has one address. */
  tableSlots = new Map();
  /** Libraries a fixed-address program contains: they are not loaded again. */
  provided = new Set();
  stats = { direct: 0, deferred: 0 };
  dlError = null;
  dlErrorBuffer = 0;

  constructor({ searchPath, wasi, trace, preopens = {} }) {
    this.searchPath = searchPath;
    this.preopens = preopens;
    this.wasiImports = wasi.getImportObject().wasi_snapshot_preview1;
    this.trace = trace ? (...args) => console.error('[loader]', ...args) : () => {};
    // libdl.so in the SDK is a stub that always fails. The loader takes its
    // place, since it is the only one who can load a library.
    this.#register({
      name: 'libdl.so',
      host: true,
      needed: [],
      exports: {
        dlopen: (namePointer) => this.#dlopen(namePointer),
        dlsym: (handle, namePointer) => this.#dlsym(handle, namePointer),
        dlerror: () => this.#dlerror(),
        dlclose: () => 0,
      },
    });
  }

  /**
   * Loads the program and its libraries. Returns the function that runs it:
   * library constructors first (they may already make WASI calls), then the
   * program's `_start`.
   */
  start(file) {
    const module = new WebAssembly.Module(fs.readFileSync(file));
    const [provides] = WebAssembly.Module.customSections(module, 'provides');
    if (provides) return this.#startFixed(path.basename(file), module, new TextDecoder().decode(provides));
    const added = this.#discover(path.basename(file));
    const [program] = added;

    // Memory layout: an unused first page, the stack, each module's data
    // back to back, then the heap, which libc grows on demand.
    const stackLow = PAGE;
    const stackHigh = stackLow + STACK_SIZE;
    let next = stackHigh;
    for (const library of added) {
      library.memoryBase = alignUp(next, library.info.memoryAlign);
      next = library.memoryBase + library.info.memorySize;
    }
    const heapBase = alignUp(next, 16);
    const pages = Math.max(Math.ceil(heapBase / PAGE) + 1, ...added.map((library) => library.info.memoryPages));
    this.memory = new WebAssembly.Memory({ initial: pages });
    this.table = new WebAssembly.Table({ element: 'anyfunc', initial: 1 });
    this.stackPointer = new WebAssembly.Global({ value: 'i32', mutable: true }, stackHigh);
    // libffi's calls with run-time signatures need code only the loader can make.
    this.#register({ name: 'libffi-host', host: true, needed: [], exports: ffiHost(this, (pointer) => this.#string(pointer)) });
    this.loaderSymbols
      .set('__stack_low', stackLow)
      .set('__stack_high', stackHigh)
      .set('__heap_base', heapBase)
      .set('__heap_end', pages * PAGE);
    this.trace(`stack ${hex(stackLow)}-${hex(stackHigh)}, heap from ${hex(heapBase)}`);

    const initialize = this.#link(added);
    return () => {
      initialize();
      program.exports._start();
    };
  }

  /**
   * A fixed-address program lays out its own memory, table and stack. Its
   * functions already have addresses: their slots in its table.
   */
  #startFixed(name, module, provides) {
    this.provided = new Set(provides.split(' '));
    const env = {};
    for (const { module: from, name: symbol } of WebAssembly.Module.imports(module)) {
      if (from === 'env') env[symbol] = this.#bindFunction(symbol);
    }
    const { exports } = new WebAssembly.Instance(module, { env, wasi_snapshot_preview1: this.wasiImports });
    this.memory = exports.memory;
    this.table = exports.__indirect_function_table;
    this.stackPointer = exports.__stack_pointer;
    this.#register({ name, module, needed: [], memoryBase: 0, tableBase: 0, exports });
    for (let slot = 0; slot < this.table.length; slot++) {
      const value = this.table.get(slot);
      if (value && !this.tableSlots.has(value)) this.tableSlots.set(value, slot);
    }
    this.#register({ name: 'libffi-host', host: true, needed: [], exports: ffiHost(this, (pointer) => this.#string(pointer)) });
    return exports._start;
  }

  /**
   * Compiles `name` and everything it needs that is not loaded yet. The
   * result is breadth-first, which is also the order symbols are looked up
   * in: the program first, then its libraries, then theirs.
   */
  #discover(name) {
    const added = [];
    const queue = [name];
    while (queue.length > 0) {
      const next = queue.shift();
      if (this.libraries.has(next) || this.provided.has(next)) continue;
      const file = this.#locate(next);
      if (!file) throw new Error(`${next}: library not found`);
      const bytes = fs.readFileSync(file);
      const module = new WebAssembly.Module(bytes);
      const info = parseDylink(module, next);
      info.memoryPages = memoryImportMinimum(bytes);
      const library = { name: next, module, info, needed: info.needed, memoryBase: 0, tableBase: 0 };
      this.#register(library, WebAssembly.Module.exports(module).map((entry) => entry.name));
      added.push(library);
      queue.push(...info.needed);
    }
    return added;
  }

  /** A bare name is looked up beside the program; a guest path goes through the preopens. */
  #locate(name) {
    if (!name.includes('/')) {
      const file = path.join(this.searchPath, name);
      return fs.existsSync(file) ? file : undefined;
    }
    for (const [guest, host] of Object.entries(this.preopens)) {
      const prefix = guest.endsWith('/') ? guest : `${guest}/`;
      if (!name.startsWith(prefix)) continue;
      const file = path.join(host, name.slice(prefix.length));
      if (fs.existsSync(file)) return file;
    }
    return undefined;
  }

  #register(library, symbols = Object.keys(library.exports)) {
    this.libraries.set(library.name, library);
    library.handle = this.handles.push(library);
    for (const symbol of symbols) {
      if (!PRIVATE_EXPORTS.has(symbol) && !this.definers.has(symbol)) {
        this.definers.set(symbol, library);
      }
    }
  }

  /**
   * Instantiates and relocates libraries that have a memory base. Returns the
   * function that runs their constructors.
   */
  #link(added) {
    // Dependencies first, so that most imports bind straight to an export.
    const ordered = [];
    const seen = new Set();
    const visit = (library) => {
      if (seen.has(library) || !added.includes(library)) return;
      seen.add(library);
      for (const name of library.needed) visit(this.libraries.get(name));
      ordered.push(library);
    };
    for (const library of added) visit(library);

    for (const library of ordered) {
      library.tableBase = this.table.length;
      this.table.grow(library.info.tableSize);
      const instance = new WebAssembly.Instance(library.module, this.#imports(library));
      library.exports = instance.exports;
      this.trace(
        `${library.name}: ${library.info.memorySize} bytes of data at ${hex(library.memoryBase)},`,
        `${library.info.tableSize} table slots from ${library.tableBase}`,
      );
    }

    this.#resolveGot();
    // Every module's pointers must be in place before any constructor runs,
    // since a constructor may call into another module.
    for (const library of ordered) library.exports.__wasm_apply_data_relocs?.();
    return () => {
      for (const library of ordered) library.exports._initialize?.();
    };
  }

  #imports(library) {
    const i32 = (value) => new WebAssembly.Global({ value: 'i32', mutable: false }, value);
    const env = {
      memory: this.memory,
      __indirect_function_table: this.table,
      __stack_pointer: this.stackPointer,
      __memory_base: i32(library.memoryBase),
      __table_base: i32(library.tableBase),
    };
    const imports = { env, wasi_snapshot_preview1: this.wasiImports, 'GOT.mem': {}, 'GOT.func': {} };
    for (const { module, name, kind } of WebAssembly.Module.imports(library.module)) {
      const weak = library.info.weakImports.has(name);
      if (module === 'GOT.mem' || module === 'GOT.func') {
        imports[module][name] = this.#gotEntry(module, name, weak);
      } else if (module === 'env' && kind === 'function') {
        env[name] = this.#bindFunction(name);
      } else if (module === 'env' && kind === 'tag') {
        env[name] = this.#tag(name);
      } else if (module === 'env' && !(name in env)) {
        throw new Error(`${library.name}: unsupported import env.${name} (${kind})`);
      }
    }
    return imports;
  }

  /**
   * Every module has to share a tag for a throw in one to be caught in another.
   * libsetjmp defines the tag longjmp throws; nothing defines the C++ one, so it is made here.
   */
  #tag(name) {
    for (const library of this.libraries.values()) {
      if (library.exports?.[name] instanceof WebAssembly.Tag) return library.exports[name];
    }
    if (name === '__cpp_exception') return (this.exceptionTag ??= new WebAssembly.Tag({ parameters: ['i32'] }));
    throw new Error(`undefined tag: ${name}`);
  }

  /**
   * An imported function binds directly to the export when its definer is
   * already running. Otherwise (a library calling back into the program, or
   * two libraries that need each other) it goes through a stub that looks
   * the function up on first call.
   */
  #bindFunction(name) {
    const definer = this.definers.get(name);
    if (definer?.exports) {
      this.stats.direct++;
      return definer.exports[name];
    }
    this.stats.deferred++;
    let target;
    return (...args) => {
      target ??= this.#function(name);
      return target(...args);
    };
  }

  #function(name) {
    const target = this.definers.get(name)?.exports?.[name];
    if (typeof target !== 'function') throw new Error(`undefined symbol: ${name}`);
    return target;
  }

  /**
   * A GOT entry is a global holding a symbol's address: a memory address for
   * data, a table slot for a function. Modules read it instead of assuming
   * where another module's symbol lives. It is filled in once the definer is
   * instantiated.
   */
  #gotEntry(module, name, weak) {
    const key = `${module}.${name}`;
    let entry = this.got.get(key);
    if (!entry) {
      entry = new WebAssembly.Global({ value: 'i32', mutable: true }, 0);
      this.got.set(key, entry);
      this.unresolvedGot.push({ entry, module, name, weak });
    }
    return entry;
  }

  #resolveGot() {
    for (const { entry, module, name, weak } of this.unresolvedGot.splice(0)) {
      const address = this.#address(name, module === 'GOT.func' ? 'function' : 'data');
      if (address === undefined && !weak) throw new Error(`undefined symbol: ${name}`);
      entry.value = address ?? 0;
    }
  }

  /** The address of a symbol as C code sees it, or undefined. */
  #address(name, expect, definer = this.definers.get(name)) {
    if (expect !== 'function' && this.loaderSymbols.has(name)) return this.loaderSymbols.get(name);
    const value = definer?.exports?.[name];
    if (typeof value === 'function' && expect !== 'data') {
      if (definer.host) throw new Error(`cannot take the address of ${name}`);
      let slot = this.tableSlots.get(value);
      if (slot === undefined) {
        slot = this.table.grow(1);
        this.table.set(slot, value);
        this.tableSlots.set(value, slot);
      }
      return slot;
    }
    // A data export is an offset from the start of its module's data.
    if (value instanceof WebAssembly.Global && expect !== 'function') {
      return definer.memoryBase + value.value;
    }
    return undefined;
  }

  // dlopen, dlsym and dlerror, called by the program through libc's names.

  #dlopen(namePointer) {
    if (namePointer === 0) return WHOLE_PROGRAM;
    // A path names one file (two packages may each have a `_common.so`); a bare name is a library.
    const asked = this.#string(namePointer);
    const name = asked.includes('/') && this.#locate(asked) ? asked : path.basename(asked);
    try {
      const loaded = this.libraries.get(name);
      if (loaded) return loaded.handle;
      const added = this.#discover(name);
      // The program is running, so the heap owns all free memory: take the
      // new modules' data from malloc, and zero it as a fresh page would be.
      const allocate = this.#function('aligned_alloc');
      for (const library of added) {
        const { memorySize, memoryAlign } = library.info;
        if (memorySize === 0) continue;
        const alignment = Math.max(memoryAlign, 16);
        library.memoryBase = allocate(alignment, alignUp(memorySize, alignment));
        if (library.memoryBase === 0) throw new Error(`${name}: out of memory`);
        new Uint8Array(this.memory.buffer, library.memoryBase, memorySize).fill(0);
      }
      this.#link(added)();
      return added[0].handle;
    } catch (error) {
      this.dlError = error.message;
      return 0;
    }
  }

  #dlsym(handle, namePointer) {
    const name = this.#string(namePointer);
    const library = handle === WHOLE_PROGRAM ? this.definers.get(name) : this.handles[handle - 1];
    const address = library && this.#address(name, 'any', library);
    if (address === undefined) {
      this.dlError = `${library?.name ?? 'invalid handle'}: undefined symbol: ${name}`;
      return 0;
    }
    return address;
  }

  #dlerror() {
    if (this.dlError === null) return 0;
    const bytes = new TextEncoder().encode(`${this.dlError}\0`);
    this.dlError = null;
    this.#function('free')(this.dlErrorBuffer);
    this.dlErrorBuffer = this.#function('malloc')(bytes.length);
    new Uint8Array(this.memory.buffer, this.dlErrorBuffer, bytes.length).set(bytes);
    return this.dlErrorBuffer;
  }

  #string(pointer) {
    const bytes = new Uint8Array(this.memory.buffer);
    return new TextDecoder().decode(bytes.subarray(pointer, bytes.indexOf(0, pointer)));
  }
}

const hex = (value) => `0x${value.toString(16)}`;

function main() {
  const args = process.argv.slice(2);
  let trace = false;
  const preopens = {};
  const env = {};
  // --trace, --dir /guest=/host (repeatable), --env NAME=value (repeatable)
  for (;;) {
    if (args[0] === '--trace') trace = !!args.shift();
    else if (args[0] === '--dir' || args[0] === '--env') {
      const [flag, pair] = args.splice(0, 2);
      const at = pair.indexOf('=');
      (flag === '--dir' ? preopens : env)[pair.slice(0, at)] = pair.slice(at + 1);
    } else break;
  }
  if (args.length === 0) {
    console.error('usage: node loader.mjs [--trace] <program.wasm> [args...]');
    return 2;
  }
  const wasi = new WASI({ version: 'preview1', args, env, preopens, returnOnExit: true });
  const loader = new Loader({ searchPath: path.dirname(args[0]), wasi, trace, preopens });
  const start = loader.start(args[0]);
  // node:wasi wants an instance that exports the memory; ours is imported.
  const status = wasi.start({ exports: { memory: loader.memory, _start: start } });
  loader.trace(
    `${loader.libraries.size} libraries, ${loader.got.size} GOT entries,`,
    `${loader.stats.direct} direct and ${loader.stats.deferred} deferred function imports`,
  );
  return status;
}

process.exitCode = main();
