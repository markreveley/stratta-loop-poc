defmodule Stratta.Loop.MixProject do
  use Mix.Project

  @jido_ref "14424fe453919d518410e3bbd4b959a7981056bc"

  @built_against [
    abnf_parsec: "2.1.0",
    crontab: "1.2.1",
    decimal: "3.2.0",
    dotenvy: "1.2.1",
    finch: "0.25.0",
    flow: "1.2.4",
    gen_stage: "1.3.2",
    hpax: "1.1.0",
    idna: "8.0.0",
    jason: "1.4.5",
    jsv: "0.28.0",
    llm_db: "2026.11.4",
    mime: "2.0.7",
    mint: "1.11.0",
    multigraph: "0.16.1-mg.5",
    nimble_options: "1.2.0",
    nimble_parsec: "1.4.2",
    nimble_pool: "~> 1.1",
    req: "0.7.5",
    req_llm: "1.31.0",
    runic: "0.1.0-alpha.13",
    sched_ex: "1.2.1",
    server_sent_events: "1.1.0",
    spark: "2.7.10",
    splode: "0.3.3",
    telemetry: "1.4.3",
    telemetry_metrics: "1.2.0",
    texture: "2.0.0",
    toml: "0.7.0",
    uniq: "0.6.3",
    websockex: "0.5.1",
    yamerl: "0.10.0",
    yaml_elixir: "2.12.2",
    zoi: "0.19.0"
  ]

  def project do
    [
      app: :stratta_loop,
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      aliases: [setup: ["deps.get", "compile"]]
    ]
  end

  def application do
    [
      mod: {Stratta.Loop.Application, []},
      extra_applications: [:logger, :crypto]
    ]
  end

  def built_against, do: [jido: @jido_ref] ++ @built_against

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    case System.get_env("STRATTA_VENDOR_DEPS") do
      nil ->
        [{:jido, github: "agentjido/jido", ref: @jido_ref}] ++
          for({app, version} <- @built_against, do: {app, version, override: true})

      dir ->
        vendored_deps(Path.expand(dir))
    end
  end

  defp vendored_deps(dir) do
    for {app, _version} <- [jido: nil] ++ @built_against do
      {app, path: Path.join(dir, Atom.to_string(app)), override: true}
    end
  end
end
