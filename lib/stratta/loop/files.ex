defmodule Stratta.Loop.Files do
  @moduledoc "Walks the files of a folder, leaving out build output, dependencies and version-control data."

  @skipped ~w(.git _build deps node_modules .elixir_ls)

  @doc "Every file under `dir`, as absolute paths, without following symbolic links to folders."
  @spec walk(String.t()) :: [String.t()]
  def walk(dir) do
    case File.ls(dir) do
      {:ok, names} ->
        names
        |> Enum.reject(&(&1 in @skipped))
        |> Enum.sort()
        |> Enum.flat_map(fn name ->
          path = Path.join(dir, name)
          if File.dir?(path) and not symlink?(path), do: walk(path), else: [path]
        end)

      {:error, _reason} ->
        []
    end
  end

  defp symlink?(path), do: match?({:ok, %File.Stat{type: :symlink}}, File.lstat(path))
end
