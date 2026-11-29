defmodule Stratta.Loop.ACP do
  @moduledoc """
  The loop as an Agent Client Protocol agent.

  ACP is the protocol Stratta already speaks to every coding agent it runs:
  JSON-RPC 2.0, one message per line, over the agent program's standard input
  and output. This module speaks the agent's side of it. A session is a
  `Stratta.Loop.Thread`; a prompt is a turn; the thread's events go out as
  `session/update` notifications; a permission request goes out as a
  `session/request_permission` request and the client's answer comes back as
  its result.

  That makes the loop a provider like any other. `Jido.Harness` can start it,
  and Stratta's thread server, timeline, app and terminal client work with it
  unchanged. Any other ACP client can drive it too.

  The server takes a `:write` function for outgoing messages and is fed
  incoming lines with `handle_line/2`, so it can be driven by a test with no
  process boundary. `main/1` connects it to standard input and output.
  """

  use GenServer

  alias Stratta.Loop.Model.Demo
  alias Stratta.Loop.Thread

  @protocol_version 1

  @doc "Starts the server. `:write` is called with each outgoing message, as a map."
  def start_link(opts), do: GenServer.start_link(__MODULE__, Map.new(opts))

  @doc "Hands the server one line read from the client."
  @spec handle_line(GenServer.server(), String.t()) :: :ok
  def handle_line(server, line), do: GenServer.cast(server, {:line, line})

  @doc """
  Runs the agent on standard input and output until the client closes them.

  The model comes from `STRATTA_LOOP_MODEL`, a name such as
  `anthropic:claude-sonnet-5-5`. With that variable unset the scripted demo
  model is used. `STRATTA_LOOP_DATA` names a folder to keep threads in.
  """
  @spec main(keyword()) :: :ok
  def main(opts \\ []) do
    {:ok, _started} = Application.ensure_all_started(:stratta_loop)

    opts =
      opts
      |> Keyword.put_new(:write, &write_stdout/1)
      |> Keyword.put_new(:model, System.get_env("STRATTA_LOOP_MODEL"))
      |> Keyword.put_new(:data_dir, System.get_env("STRATTA_LOOP_DATA"))

    {:ok, server} = start_link(opts)
    read(server)
  end

  @impl true
  def init(opts) do
    {model, client} =
      case opts[:model] do
        name when name in [nil, "", "demo"] -> {Demo.model(), Demo}
        name -> {name, opts[:client]}
      end

    state = %{
      write: Map.fetch!(opts, :write),
      model: model,
      client: client,
      data_dir: opts[:data_dir],
      thread_opts: Map.new(opts[:thread_opts] || []),
      prompts: %{},
      permissions: %{},
      started: MapSet.new(),
      next_id: 1
    }

    {:ok, state}
  end

  @impl true
  def handle_cast({:line, line}, state) do
    case JSON.decode(String.trim(line)) do
      {:ok, %{"method" => method, "id" => id} = message} ->
        {:noreply, request(method, id, message["params"] || %{}, state)}

      {:ok, %{"method" => method} = message} ->
        {:noreply, notification(method, message["params"] || %{}, state)}

      {:ok, %{"id" => id} = message} ->
        {:noreply, response(id, message, state)}

      _unreadable ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_info({:stratta_loop_event, event}, state), do: {:noreply, event(event, state)}
  def handle_info(_message, state), do: {:noreply, state}

  defp request("initialize", id, _params, state) do
    reply(state, id, %{
      "protocolVersion" => @protocol_version,
      "agentCapabilities" => %{
        "loadSession" => false,
        "promptCapabilities" => %{"image" => false, "audio" => false, "embeddedContext" => false}
      },
      "agentInfo" => %{"name" => "stratta-loop", "version" => "0.1.0"},
      "authMethods" => []
    })
  end

  defp request("session/new", id, params, state) do
    session_id = "loop-" <> (:crypto.strong_rand_bytes(6) |> Base.encode16(case: :lower))

    opts =
      Map.merge(state.thread_opts, %{
        id: session_id,
        cwd: params["cwd"] || File.cwd!(),
        model: state.model,
        client: state.client,
        data_dir: state.data_dir,
        sink: self()
      })

    case Thread.start(opts) do
      {:ok, _pid} -> reply(state, id, %{"sessionId" => session_id})
      {:error, reason} -> error(state, id, -32_000, "could not start a session: #{inspect(reason, limit: 6)}")
    end
  end

  defp request("session/prompt", id, %{"sessionId" => session_id} = params, state) do
    text = for(%{"text" => text} <- List.wrap(params["prompt"]), is_binary(text), do: text) |> Enum.join("\n")

    case send_input(session_id, text) do
      {:ok, _turn_id} -> %{state | prompts: Map.put(state.prompts, session_id, id)}
      {:error, :busy} -> error(state, id, -32_000, "a turn is already running in this session")
      {:error, :unknown_session} -> error(state, id, -32_602, "no session #{session_id}")
    end
  end

  defp request("session/close", id, _params, state), do: reply(state, id, %{})

  defp request(method, id, _params, state), do: error(state, id, -32_601, "Method not found: #{method}")

  defp notification("session/cancel", %{"sessionId" => session_id}, state) do
    if alive?(session_id), do: Thread.interrupt(session_id)
    state
  end

  defp notification(_method, _params, state), do: state

  defp response(id, message, state) do
    case Map.pop(state.permissions, id) do
      {nil, _permissions} ->
        state

      {{session_id, request_id}, permissions} ->
        {decision, opts} = decision(get_in(message, ["result", "outcome"]))
        if alive?(session_id), do: Thread.respond_approval(session_id, request_id, decision, opts)
        %{state | permissions: permissions}
    end
  end

  defp decision(%{"outcome" => "selected", "optionId" => "allow-always"}),
    do: {:approve, [actor: "acp-client", always: true]}

  defp decision(%{"outcome" => "selected", "optionId" => "allow" <> _rest}), do: {:approve, [actor: "acp-client"]}
  defp decision(_other), do: {:deny, [actor: "acp-client"]}

  defp event(%{type: :output_text_delta, payload: %{"text" => text}} = event, state) do
    update(state, event, %{"sessionUpdate" => "agent_message_chunk", "content" => %{"type" => "text", "text" => text}})
  end

  defp event(%{type: :tool_call, payload: payload} = event, state) do
    tool_call_id = payload["toolCallId"]

    if MapSet.member?(state.started, tool_call_id) do
      update(state, event, %{
        "sessionUpdate" => "tool_call_update",
        "toolCallId" => tool_call_id,
        "status" => payload["status"]
      })
    else
      state = %{state | started: MapSet.put(state.started, tool_call_id)}
      update(state, event, Map.put(payload, "sessionUpdate", "tool_call"))
    end
  end

  defp event(%{type: :tool_result, payload: payload} = event, state) do
    update(state, event, Map.put(payload, "sessionUpdate", "tool_call_update"))
  end

  defp event(%{type: :approval_requested, payload: payload} = event, state) do
    id = "permission-#{state.next_id}"

    state.write.(%{
      "jsonrpc" => "2.0",
      "id" => id,
      "method" => "session/request_permission",
      "params" => %{
        "sessionId" => event.session_id,
        "toolCall" => Map.put(payload["tool_call"], "status", "pending"),
        "options" => payload["options"]
      }
    })

    %{
      state
      | next_id: state.next_id + 1,
        permissions: Map.put(state.permissions, id, {event.session_id, event.request_id})
    }
  end

  defp event(%{type: type} = event, state) when type in [:turn_completed, :turn_interrupted, :turn_failed] do
    case Map.pop(state.prompts, event.session_id) do
      {nil, _prompts} ->
        state

      {id, prompts} ->
        state = %{state | prompts: prompts}

        case {type, event.payload["stopped"]} do
          {:turn_completed, _stopped} -> reply(state, id, %{"stopReason" => "end_turn"})
          {:turn_interrupted, "limits"} -> reply(state, id, %{"stopReason" => "max_turn_requests"})
          {:turn_interrupted, _operator} -> reply(state, id, %{"stopReason" => "cancelled"})
          {:turn_failed, _stopped} -> error(state, id, -32_000, event.payload["error"] || "the turn failed")
        end
    end
  end

  defp event(_other, state), do: state

  defp update(state, event, update) do
    state.write.(%{
      "jsonrpc" => "2.0",
      "method" => "session/update",
      "params" => %{"sessionId" => event.session_id, "update" => update}
    })

    state
  end

  defp reply(state, id, result) do
    state.write.(%{"jsonrpc" => "2.0", "id" => id, "result" => result})
    state
  end

  defp error(state, id, code, message) do
    state.write.(%{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => message}})
    state
  end

  defp send_input(session_id, text) do
    if alive?(session_id), do: Thread.send_input(session_id, text), else: {:error, :unknown_session}
  end

  defp alive?(session_id), do: Registry.lookup(Stratta.Loop.Registry, session_id) != []

  defp read(server) do
    case IO.binread(:stdio, :line) do
      line when is_binary(line) ->
        handle_line(server, line)
        read(server)

      _closed ->
        :ok
    end
  end

  defp write_stdout(message), do: IO.binwrite(:stdio, [JSON.encode!(message), "\n"])
end
