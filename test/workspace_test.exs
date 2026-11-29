defmodule Stratta.Loop.WorkspaceTest do
  use Stratta.Loop.Case, async: true

  alias Stratta.Loop.Workspace

  test "a path under the folder is inside it, and is named relative to it", %{dir: dir} do
    assert %{inside?: true, relative: "lib/a.ex"} = Workspace.resolve(dir, "lib/a.ex")
    assert %{inside?: true, relative: "."} = Workspace.resolve(dir, ".")
  end

  test "a path that climbs out with .. is outside", %{dir: dir} do
    assert %{inside?: false, path: "/etc/passwd"} = Workspace.resolve(dir, "../../../../../../etc/passwd")
    assert %{inside?: false} = Workspace.resolve(dir, "lib/../../elsewhere.txt")
  end

  test "an absolute path elsewhere is outside", %{dir: dir} do
    assert %{inside?: false, path: "/etc/hosts"} = Workspace.resolve(dir, "/etc/hosts")
  end

  test "a folder beside the workspace whose name begins with its name is outside", %{dir: dir, root: root} do
    File.mkdir_p!(Path.join(root, "work-other"))
    assert %{inside?: false} = Workspace.resolve(dir, "../work-other/secret.txt")
  end

  test "a symbolic link that leaves the folder is followed, and what it points at is outside", %{dir: dir, root: root} do
    File.mkdir_p!(Path.join(root, "outside"))
    File.write!(Path.join(root, "outside/secret.txt"), "secret")
    File.ln_s!(Path.join(root, "outside"), Path.join(dir, "link"))

    assert %{inside?: false} = resolved = Workspace.resolve(dir, "link/secret.txt")
    assert resolved.path == Workspace.real(Path.join(root, "outside/secret.txt"))
  end

  test "a symbolic link that stays in the folder is inside", %{dir: dir} do
    File.mkdir_p!(Path.join(dir, "real"))
    File.ln_s!(Path.join(dir, "real"), Path.join(dir, "alias"))
    assert %{inside?: true, relative: "real/new.txt"} = Workspace.resolve(dir, "alias/new.txt")
  end

  test "a file that does not exist yet resolves through the links above it", %{dir: dir, root: root} do
    File.mkdir_p!(Path.join(root, "outside"))
    File.ln_s!(Path.join(root, "outside"), Path.join(dir, "out"))
    assert %{inside?: false} = Workspace.resolve(dir, "out/not-yet/created.txt")
  end

  test "a link that points at itself does not hang", %{dir: dir} do
    File.ln_s!("loop", Path.join(dir, "loop"))
    assert %{inside?: true} = Workspace.resolve(dir, "loop/x")
  end

  test "the folder itself may be reached through a link", %{dir: dir, root: root} do
    File.ln_s!(dir, Path.join(root, "work-link"))
    assert %{inside?: true, relative: "a.txt"} = Workspace.resolve(Path.join(root, "work-link"), "a.txt")
  end
end
