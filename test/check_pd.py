import pandas as pd, numpy as np, io
print(pd.__version__)
f = pd.DataFrame({"k": [i % 10 for i in range(100_000)], "v": range(100_000)})
print(f.groupby("k").v.sum().tolist()[:3])
g = pd.read_csv(io.StringIO("a,b,when\n1,x,2026-01-02\n2,y,2026-03-04\n3,x,2027-05-06"), parse_dates=["when"])
print(g.dtypes.astype(str).tolist(), g.merge(pd.DataFrame({"b": ["x", "y"], "w": [10.5, 20.0]})).w.sum(), g.when.dt.year.tolist())
s = pd.Series(np.arange(10.0)).rolling(3).mean(); print(s.iloc[-1], s.isna().sum())
print(pd.date_range("2026-01-01", periods=3, freq="ME", tz="Europe/Paris")[1], f.pivot_table(index="k", values="v", aggfunc="mean").iloc[0, 0])
print(g.to_json(orient="records", date_format="iso")[:60], pd.Timestamp("2026-12-03").day_name(), sorted(pd.Categorical(["b", "a", "b"]).categories))
