defmodule Stratta.LoopAdapter do
  @moduledoc """
  A Jido.Harness provider profile for the loop: the agent whose turns Stratta's
  own code runs, in the stratta-loop-poc repository.

  The loop is started the way every other agent is, as a child process that
  speaks the Agent Client Protocol on its standard input and output. Nothing
  else in Stratta changes: the thread server, the timeline, the app and the
  terminal client treat it as one more provider.

  The program to run is `stratta-loop-acp` from a built stratta-loop checkout.
  It is found, in order, in `config :stratta, :loop_acp`, in the environment
  variable `STRATTA_LOOP_ACP`, and on `PATH`. Until one of those names a file
  that can be run, the provider is listed as not installed.
  """
  @behaviour Jido.Harness.Adapter

  alias Jido.Harness.{ACPAgentSpec, AdapterSpec, Capabilities, ProviderStatus}

  @program "stratta-loop-acp"

  @impl true
  def spec do
    executable = executable() || @program

    AdapterSpec.new!(
      provider: :loop,
      name: "Stratta Loop",
      executable: executable,
      capabilities:
        Capabilities.new!(
          streaming?: true,
          tool_calls?: true,
          tool_results?: true,
          file_changes?: true,
          native_cancel?: true
        ),
      acp_agent:
        ACPAgentSpec.native(executable, [], %{
          maturity: :experimental,
          capabilities: %{
            load_session: false,
            follow_up: true,
            steer: false,
            interrupt: true,
            approvals: true,
            mcp: false
          },
          session_options: [],
          configuration_options: []
        }),
      normalized_options: [],
      provider_options: []
    )
  end

  @impl true
  def status(_config) do
    executable = executable()
    ready = not is_nil(executable)

    {:ok,
     ProviderStatus.new!(
       provider: :loop,
       installed: ready,
       compatible: ready,
       authenticated: true,
       smoke_ready: ready,
       session_ready: ready,
       version: "0.1.0",
       executable: executable || @program,
       capabilities: spec().capabilities,
       acp_agent: spec().acp_agent
     )}
  end

  @doc "The loop's ACP program, or nil when none is configured or on `PATH`."
  def executable do
    [Application.get_env(:stratta, :loop_acp), System.get_env("STRATTA_LOOP_ACP")]
    |> Enum.find(&runnable?/1)
    |> Kernel.||(System.find_executable(@program))
  end

  defp runnable?(path) when is_binary(path) and path != "" do
    match?({:ok, %File.Stat{type: :regular, mode: mode}} when Bitwise.band(mode, 0o111) != 0, File.stat(path))
  end

  defp runnable?(_path), do: false
end
