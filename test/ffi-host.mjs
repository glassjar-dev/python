// The loader's half of libffi-wasi (see ../runtime/libffi/ffi.c). WebAssembly cannot
// call with a signature chosen at run time, so for each signature this writes
// a module of one function and instantiates it against the program's memory
// and function table.

const TYPE = { i: 0x7f, I: 0x7e, f: 0x7d, d: 0x7c };
const LOAD = { i: 0x28, I: 0x29, f: 0x2a, d: 0x2b };
const STORE = { i: 0x36, I: 0x37, f: 0x38, d: 0x39 };
const I32 = 0x7f;

function leb(value) {
  const bytes = [];
  do {
    bytes.push((value & 0x7f) | (value > 0x7f ? 0x80 : 0));
    value >>>= 7;
  } while (value);
  return bytes;
}
/** A signed LEB128 of a small non-negative number. */
const sleb = (value) => (value & 0x40 ? [...leb(value).slice(0, -1), (value & 0x7f) | 0x80, value >>> 7] : leb(value));
const vec = (items) => [...leb(items.length), ...items.flat()];
const name = (text) => vec([...new TextEncoder().encode(text)]);
const section = (id, body) => [id, ...leb(body.length), ...body];
const functionType = (params, results) => [0x60, ...vec(params), ...vec(results)];
const localGet = (index) => [0x20, ...leb(index)];
const memory = (op, offset) => [op, 0, ...leb(offset)];
const CALL_INDIRECT = [0x11, 1, 0]; // type 1, table 0
/** env.memory and env.__indirect_function_table, as any module of the program imports them. */
const SHARED = [
  [...name('env'), ...name('memory'), 0x02, 0x00, 0x00],
  [...name('env'), ...name('__indirect_function_table'), 0x01, 0x70, 0x00, 0x00],
];

/** A module exporting one function, `f`, of type 0. Type 1 is what it calls through the table. */
function build(types, imports, locals, code) {
  const body = [...vec(locals), ...code, 0x0b];
  return new WebAssembly.Module(
    new Uint8Array([
      ...[0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00],
      ...section(1, vec(types)),
      ...section(2, vec([...SHARED, ...imports])),
      ...section(3, vec([[0]])),
      ...section(7, vec([[...name('f'), 0x00, 0x00]])),
      ...section(10, vec([[...leb(body.length), ...body]])),
    ]),
  );
}

function parse(signature) {
  const [params, result] = signature.split(':');
  return { params: [...params], result, type: functionType([...params].map((c) => TYPE[c]), [...result].map((c) => TYPE[c])) };
}

/** `f(fn, values, result)`: loads the values, calls `fn`, stores what it returns. */
function callerModule(signature) {
  const { params, result, type } = parse(signature);
  return build([functionType([I32, I32, I32], []), type], [], [], [
    ...(result ? localGet(2) : []),
    ...params.flatMap((c, i) => [...localGet(1), ...memory(LOAD[c], 8 * i)]),
    ...localGet(0),
    ...CALL_INDIRECT,
    ...(result ? memory(STORE[result], 0) : []),
  ]);
}

/** `f(...)` of the signature: stores its arguments on the stack and calls `enter(values, result, data)`. */
function closureModule(signature) {
  const { params, result, type } = parse(signature);
  const frame = (8 * (params.length + 1) + 15) & ~15;
  const base = params.length;
  const global = (text, mutable) => [...name('env'), ...name(text), 0x03, I32, mutable];
  const [STACK_POINTER, ENTER, DATA] = [0, 1, 2];
  return build(
    [type, functionType([I32, I32, I32], [])],
    [global('__stack_pointer', 1), global('enter', 0), global('data', 0)],
    [[1, I32]],
    [
      ...[0x23, STACK_POINTER, 0x41, ...sleb(frame), 0x6b, 0x22, base, 0x24, STACK_POINTER],
      ...params.flatMap((c, i) => [...localGet(base), ...localGet(i), ...memory(STORE[c], 8 * i)]),
      ...[...localGet(base), ...localGet(base), 0x41, ...sleb(8 * params.length), 0x6a],
      ...[0x23, DATA, 0x23, ENTER, ...CALL_INDIRECT],
      ...[...localGet(base), 0x41, ...sleb(frame), 0x6a, 0x24, STACK_POINTER],
      ...(result ? [...localGet(base), ...memory(LOAD[result], 8 * params.length)] : []),
    ],
  );
}

/**
 * The functions libffi-wasi imports, for a program with this memory, table and
 * stack pointer. `string` reads the C string at an address.
 */
export function ffiHost({ memory, table, stackPointer }, string) {
  const env = { memory, __indirect_function_table: table, __stack_pointer: stackPointer };
  const callers = new Map();
  const closures = new Map();
  const free = [];
  const cached = (cache, signature, make) => cache.get(signature) ?? cache.set(signature, make(signature)).get(signature);
  const attempt = (make) => {
    try {
      return make();
    } catch (error) {
      if (error instanceof WebAssembly.CompileError) return null;
      throw error;
    }
  };
  const constant = (value) => new WebAssembly.Global({ value: 'i32' }, value);
  return {
    // A signature the engine refuses (too many parameters) gives 0: libffi reports it.
    __wasm_ffi_caller(signature) {
      return cached(callers, string(signature), (text) => {
        const call = attempt(() => new WebAssembly.Instance(callerModule(text), { env }).exports.f);
        if (!call) return 0;
        const slot = table.grow(1);
        table.set(slot, call);
        return slot;
      });
    },
    __wasm_ffi_closure_alloc: () => free.pop() ?? table.grow(1),
    __wasm_ffi_closure_prepare(code, signature, enter, data) {
      const module = cached(closures, string(signature), (text) => attempt(() => closureModule(text)));
      if (!module) return 0;
      const imports = { env: { ...env, enter: constant(enter), data: constant(data) } };
      table.set(code, new WebAssembly.Instance(module, imports).exports.f);
      return 1;
    },
    __wasm_ffi_closure_free(code) {
      table.set(code, null);
      free.push(code);
    },
  };
}
