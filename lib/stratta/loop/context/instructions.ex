defmodule Stratta.Loop.Context.Instructions do
  @moduledoc """
  Builds the system message of a thread from named parts, and says what each
  part is.

  The parts are joined in a fixed order, the ones that never change first:
  who the agent is, the rules of this harness, the project's own instruction
  file, anything the operator set for the thread, and last the environment.
  A provider can reuse its work on a prefix it has seen before, so text that
  changes is kept at the end, and the date is given to the day and no finer.

  Each part is returned with its size and a hash. A thread reports them when
  they change, so the operator can see exactly what the model was told and
  when that changed.
  """

  @project_files ["AGENTS.md", "CLAUDE.md"]
  @project_bytes 16_000

  @type part :: %{name: String.t(), bytes: non_neg_integer(), sha: String.t(), source: String.t()}
  @type t :: %{text: String.t(), parts: [part()], digest: String.t()}

  @doc "The instructions for a thread working in `cwd`."
  @spec build(String.t(), keyword()) :: t()
  def build(cwd, opts \\ []) do
    parts = Enum.reject([role(), rules(), project(cwd), thread(opts[:extra]), environment(cwd, opts)], &is_nil/1)
    text = Enum.map_join(parts, "\n\n", & &1.text)

    %{
      text: text,
      parts: Enum.map(parts, &%{name: &1.name, bytes: byte_size(&1.text), sha: sha(&1.text), source: &1.source}),
      digest: sha(text)
    }
  end

  defp role do
    part("role", "Stratta.Loop", """
    # Role

    You are a coding agent working in one folder of the operator's machine, inside Stratta. \
    You read, search, edit and run commands with the tools you are given. Work in small steps. \
    Check your work with the project's own checks when it has them. \
    At the end, say plainly what you changed, what you ran, and what you did not do.
    """)
  end

  defp rules do
    part("rules", "Stratta.Loop", """
    # Working rules

    - Paths are relative to the workspace root. Nothing outside it can be read or written.
    - Ask for at most four tool calls in one message.
    - Read a file before you change it. Use edit_file to change part of a file and write_file for a new file.
    - An edit or a command may wait for the operator to allow it. If a call comes back refused, \
    do not repeat it: choose another way, or say what you need and stop.
    - A result marked set_aside was removed to save room. Call recall_entry with its entry number to read it again.
    """)
  end

  defp project(cwd) do
    Enum.find_value(@project_files, fn name ->
      path = Path.join(cwd, name)

      with true <- File.regular?(path),
           {:ok, text} <- File.read(path),
           true <- String.valid?(text) and String.trim(text) != "" do
        part("project", name, "# Project instructions (from #{name})\n\n" <> clip(text))
      else
        _missing -> nil
      end
    end)
  end

  defp thread(extra) when extra in [nil, ""], do: nil
  defp thread(extra), do: part("thread", "operator", "# Instructions for this thread\n\n" <> String.trim(extra))

  defp environment(cwd, opts) do
    today = opts[:today] || Date.utc_today()
    {family, name} = :os.type()

    lines =
      ["- Workspace root: #{cwd}", "- Platform: #{family}/#{name}", "- Date: #{Date.to_iso8601(today)}"] ++
        case branch(cwd) do
          nil -> []
          branch -> ["- Git branch: #{branch}"]
        end

    part("environment", "Stratta.Loop", "# Environment\n\n" <> Enum.join(lines, "\n"))
  end

  defp branch(cwd) do
    with git when is_binary(git) <- System.find_executable("git"),
         {out, 0} <- System.cmd(git, ["rev-parse", "--abbrev-ref", "HEAD"], cd: cwd, stderr_to_stdout: true) do
      String.trim(out)
    else
      _no_git -> nil
    end
  end

  defp part(name, source, text), do: %{name: name, source: source, text: String.trim(text)}

  defp clip(text) when byte_size(text) <= @project_bytes, do: String.trim(text)

  defp clip(text) do
    kept = text |> String.slice(0, @project_bytes) |> String.trim()
    kept <> "\n\n(The rest of this file was left out: it is longer than #{@project_bytes} bytes.)"
  end

  defp sha(text), do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower) |> binary_part(0, 12)
end
