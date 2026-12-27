[
  inputs: ["mix.exs", "config/*.exs", "apps/*/mix.exs", "apps/*/{lib,test,priv}/**/*.{ex,exs}"],
  import_deps: [:ecto, :ecto_sql, :phoenix]
]
