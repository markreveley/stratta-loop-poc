defmodule Stratta.Loop.ACPTest do
  use Stratta.Loop.Case

  alias Stratta.Loop.ACP

  setup %{dir: dir} do
    File.write!(Path.join(dir, "README.md"), "# Demo\n")
    test = self()
    {:ok, server} = ACP.start_link(write: &send(test, {:out, &1}), model: "demo")
    {:ok, server: server}
  end

  defp call(server, id, method, params) do
    ACP.handle_line(server, JSON.encode!(%{"jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params}))
  end

  defp notify(server, method, params) do
    ACP.handle_line(server, JSON.encode!(%{"jsonrpc" => "2.0", "method" => method, "params" => params}))
  end

  defp answer(server, id, option) do
    outcome = %{"outcome" => "selected", "optionId" => option}
    ACP.handle_line(server, JSON.encode!(%{"jsonrpc" => "2.0", "id" => id, "result" => %{"outcome" => outcome}}))
  end

  defp out do
    receive do
      {:out, message} -> message
    after
      10_000 -> flunk("the agent sent nothing")
    end
  end

  defp new_session(server, dir) do
    call(server, 1, "initialize", %{"protocolVersion" => 1})
    assert %{"id" => 1, "result" => %{"protocolVersion" => 1, "agentCapabilities" => %{"loadSession" => false}}} = out()
    call(server, 2, "session/new", %{"cwd" => dir, "mcpServers" => []})
    assert %{"id" => 2, "result" => %{"sessionId" => session}} = out()
    session
  end

  defp until_result(server, id, option, acc \\ []) do
    case out() do
      %{"id" => ^id} = result ->
        {Enum.reverse(acc), result}

      %{"method" => "session/request_permission", "id" => request} = message ->
        if option, do: answer(server, request, option)
        until_result(server, id, option, [message | acc])

      message ->
        until_result(server, id, option, [message | acc])
    end
  end

  defp updates(messages, kind) do
    for %{"method" => "session/update", "params" => %{"update" => %{"sessionUpdate" => ^kind} = update}} <- messages,
        do: update
  end

  defp prompt(server, id, session, text) do
    call(server, id, "session/prompt", %{"sessionId" => session, "prompt" => [%{"type" => "text", "text" => text}]})
  end

  test "a prompt runs a turn: text, tool calls with their results, and a stop reason", %{server: server, dir: dir} do
    session = new_session(server, dir)
    prompt(server, 3, session, "what is here?")
    {messages, result} = until_result(server, 3, "allow-once")

    assert %{"result" => %{"stopReason" => "end_turn"}} = result
    assert Enum.all?(messages, &(get_in(&1, ["params", "sessionId"]) == session))
    assert [_ | _] = updates(messages, "agent_message_chunk")

    assert [%{"title" => "List files in .", "status" => "pending", "kind" => "search"} | _] =
             updates(messages, "tool_call")

    statuses = messages |> updates("tool_call_update") |> Enum.map(& &1["status"])
    assert "in_progress" in statuses and "completed" in statuses
  end

  test "an edit is put to the client with the change, and runs only when allowed", %{server: server, dir: dir} do
    session = new_session(server, dir)
    prompt(server, 3, session, "please create a file")
    {messages, result} = until_result(server, 3, "allow-once")

    assert %{"result" => %{"stopReason" => "end_turn"}} = result
    assert [write, _command] = for(%{"method" => "session/request_permission"} = m <- messages, do: m["params"])
    assert %{"toolCall" => %{"title" => "Create STRATTA_DEMO.md", "status" => "pending", "content" => content}} = write
    assert [%{"type" => "diff", "oldText" => "", "newText" => new}] = content
    assert new =~ "please create a file"
    assert Enum.map(write["options"], & &1["optionId"]) == ["allow-once", "allow-always", "reject-once"]
    assert File.exists?(Path.join(dir, "STRATTA_DEMO.md"))
  end

  test "a rejected edit is not made, and the turn still ends", %{server: server, dir: dir} do
    session = new_session(server, dir)
    prompt(server, 3, session, "please create a file")
    {messages, result} = until_result(server, 3, "reject-once")

    assert %{"result" => %{"stopReason" => "end_turn"}} = result
    assert "failed" in (messages |> updates("tool_call_update") |> Enum.map(& &1["status"]))
    refute File.exists?(Path.join(dir, "STRATTA_DEMO.md"))
  end

  test "allowing always stops the same tool from asking again in the session", %{server: server, dir: dir} do
    session = new_session(server, dir)
    prompt(server, 3, session, "please create a file")
    {first, _result} = until_result(server, 3, "allow-always")
    assert length(for %{"method" => "session/request_permission"} = m <- first, do: m) == 2

    prompt(server, 4, session, "please change the file again")
    {second, result} = until_result(server, 4, "allow-always")
    assert %{"result" => %{"stopReason" => "end_turn"}} = result
    assert [] = for(%{"method" => "session/request_permission"} = m <- second, do: m)
  end

  test "a cancel while a request waits ends the prompt as cancelled", %{server: server, dir: dir} do
    session = new_session(server, dir)
    prompt(server, 3, session, "please create a file")

    waiting = fn waiting ->
      case out() do
        %{"method" => "session/request_permission"} -> :ok
        _other -> waiting.(waiting)
      end
    end

    waiting.(waiting)
    notify(server, "session/cancel", %{"sessionId" => session})
    {_messages, result} = until_result(server, 3, nil)

    assert %{"result" => %{"stopReason" => "cancelled"}} = result
    refute File.exists?(Path.join(dir, "STRATTA_DEMO.md"))
  end

  test "a second prompt during a turn, an unknown session and an unknown method are errors", %{server: server, dir: dir} do
    session = new_session(server, dir)
    prompt(server, 3, session, "please create a file")
    prompt(server, 4, session, "and another")
    {_messages, busy} = until_result(server, 4, nil)
    assert %{"error" => %{"code" => -32_000}} = busy
    notify(server, "session/cancel", %{"sessionId" => session})
    until_result(server, 3, nil)

    prompt(server, 5, "no-such-session", "hello")
    assert {_, %{"error" => %{"code" => -32_602}}} = until_result(server, 5, nil)

    call(server, 6, "session/fly", %{})

    assert {_, %{"error" => %{"code" => -32_601, "message" => "Method not found: session/fly"}}} =
             until_result(server, 6, nil)
  end

  test "a line that is not JSON is ignored", %{server: server, dir: dir} do
    ACP.handle_line(server, "this is not json\n")
    assert is_binary(new_session(server, dir))
  end
end
