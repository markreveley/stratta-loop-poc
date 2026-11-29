defmodule Stratta.Loop.Workspace do
  @moduledoc """
  Paths, confined to one folder.

  Every tool resolves the path it was given through `resolve/2` before it
  touches the disk. A path that leaves the folder is reported as outside it,
  whether it leaves by `..`, by being absolute, or through a symbolic link.
  The policy decides what to do about a path that is outside; this module only
  says where a path really points.
  """

  @type resolved :: %{path: String.t(), relative: String.t(), inside?: boolean()}

  @doc "Where `path` points when read from the folder `root`."
  @spec resolve(String.t(), String.t()) :: resolved()
  def resolve(root, path) when is_binary(root) and is_binary(path) do
    root = real(Path.expand(root))
    target = real(Path.expand(path, root))
    inside? = target == root or String.starts_with?(target, root <> "/")

    %{path: target, relative: if(inside?, do: relative(target, root), else: target), inside?: inside?}
  end

  @doc "The path `path` names once every symbolic link on the way has been followed."
  @spec real(String.t()) :: String.t()
  def real(path), do: walk(Path.expand(path), 0)

  defp walk(path, depth) do
    [root | segments] = Path.split(path)
    Enum.reduce(segments, root, fn segment, acc -> follow(Path.join(acc, segment), depth) end)
  end

  defp follow(path, depth) when depth > 40, do: path

  defp follow(path, depth) do
    case :file.read_link_all(path) do
      {:ok, target} -> walk(Path.expand(to_string(target), Path.dirname(path)), depth + 1)
      {:error, _not_a_link} -> path
    end
  end

  defp relative(target, root) when target == root, do: "."
  defp relative(target, root), do: Path.relative_to(target, root)
end
