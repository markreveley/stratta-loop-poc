defmodule Stratta.Loop.Tools.RunCommand do
  @moduledoc """
  Runs a shell command in the thread's folder and returns its exit status and
  output.

  The command line is handed to `sh -c` as one argument; nothing is spliced
  into it. Output is bounded: when it is long, its start and its end are kept
  and the middle is left out. A command that runs past its time limit is
  killed and reported as timed out. Only the shell itself is killed, so a
  process it started in the background can outlive it.
  """

  @behaviour Stratta.Loop.Tool

  alias Jido.Joi
  alias Stratta.Loop.{Gate, Tool, Workspace}

  @head_bytes 6_000
  @tail_bytes 18_000

  use Jido.Action,
    name: "run_command",
    description:
      "Run a shell command in the workspace root and return its exit status and combined output. Use it for tests, builds and git.",
    schema:
      Joi.object(%{
        command: Joi.string(description: "The command line, as you would type it in a shell"),
        timeout_ms:
          Joi.integer(gte: 100, lte: 600_000, description: "Time limit in milliseconds") |> Joi.default(60_000)
      })

  @impl Stratta.Loop.Tool
  def effect(params, cwd) do
    Tool.effect(:execute, "Run: " <> String.slice(params.command, 0, 120),
      command: params.command,
      paths: [Workspace.resolve(cwd, ".")]
    )
  end

  @impl Jido.Action
  def run(params, context) do
    cwd = Gate.cwd(context)

    case System.find_executable("sh") do
      nil -> Tool.failure("no sh was found to run the command with")
      sh -> {:ok, execute(sh, params.command, cwd, Map.get(params, :timeout_ms, 60_000))}
    end
  end

  defp execute(sh, command, cwd, timeout_ms) do
    port =
      Port.open({:spawn_executable, sh}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        :hide,
        args: ["-c", command],
        cd: cwd
      ])

    deadline = System.monotonic_time(:millisecond) + timeout_ms
    {status, output} = collect(port, deadline, [])

    %{
      command: command,
      exit_status: if(status == :timeout, do: nil, else: status),
      timed_out: status == :timeout,
      output: bound(IO.iodata_to_binary(output))
    }
  end

  defp collect(port, deadline, acc) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {^port, {:data, data}} -> collect(port, deadline, [acc, data])
      {^port, {:exit_status, status}} -> {status, acc}
    after
      remaining ->
        kill(port)
        {:timeout, acc}
    end
  end

  defp kill(port) do
    case Port.info(port, :os_pid) do
      {:os_pid, pid} -> System.cmd("kill", ["-KILL", Integer.to_string(pid)], stderr_to_stdout: true)
      nil -> :ok
    end

    if Port.info(port), do: Port.close(port)
    flush(port)
  end

  defp flush(port) do
    receive do
      {^port, _message} -> flush(port)
    after
      0 -> :ok
    end
  end

  defp bound(output) do
    output = if String.valid?(output), do: output, else: String.replace_invalid(output)

    if byte_size(output) <= @head_bytes + @tail_bytes do
      output
    else
      head = String.slice(output, 0, @head_bytes)
      tail = String.slice(output, -@tail_bytes, @tail_bytes)
      head <> "\n… (#{byte_size(output) - byte_size(head) - byte_size(tail)} bytes left out) …\n" <> tail
    end
  end
end
