defmodule Stratta.Loop.Thread do
  @moduledoc """
  One process per thread whose model loop Stratta owns.

  It is to a loop thread what `Stratta.ThreadServer` is to a thread that runs
  somebody else's agent, with one difference in what it holds. A ThreadServer
  holds a session with a program that keeps the conversation. This process
  holds the conversation: a Jido Agent value whose state is the `Jido.Session`.

  A turn is one evaluation of the Agent's Flow, run in a task so that this
  process stays free to answer. While the task runs it reaches back here for
  two things: to report an event, and to ask whether a tool call may run.
  This process numbers the events, keeps them, and passes them on. It answers
  a question about a tool call from the thread's rules, or by holding the
  call open until the operator answers.

  When the task returns, the Agent it returns becomes the thread's Agent. A
  turn that crashes returns nothing, and the thread is as it was before.
  """

  use GenServer, restart: :transient

  alias Stratta.Loop.{Agent, Event, Events, Policy, Store}
  alias Stratta.Loop.Context.Instructions

  @kept_assemblies 50

  @type id :: String.t()

  @doc """
  Starts a thread under the application's supervisor.

  Options: `:id`, `:cwd` and `:model` are required. `:model` is a model name
  such as `"anthropic:claude-sonnet-5-5"`; `:client` is the inference client
  module, and when it is left out the model is called through ReqLLM. `:options` and `:limits` go to the Flow as they are.
  `:policy` is a list of rules, `:budget` a map for
  `Stratta.Loop.Context.Shaping`, `:system_prompt` text for this thread's
  instructions, `:sink` a pid or a function that is handed every event, and
  `:data_dir` the folder the thread is kept in.
  """
  @spec start(keyword() | map()) :: DynamicSupervisor.on_start_child()
  def start(opts), do: DynamicSupervisor.start_child(Stratta.Loop.ThreadSupervisor, {__MODULE__, Map.new(opts)})

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: via(Map.fetch!(opts, :id)))

  @doc "The name a thread's process is registered under."
  def via(id), do: {:via, Registry, {Stratta.Loop.Registry, id}}

  @doc "Starts a turn with the operator's message. Refused while a turn is running."
  @spec send_input(id(), String.t()) :: {:ok, String.t()} | {:error, :busy}
  def send_input(id, text) when is_binary(text), do: GenServer.call(via(id), {:input, text})

  @doc """
  Answers a permission request.

  Options: `:actor` names who answered, `:reason` is passed to the model when
  the answer is a denial, and `always: true` with an approval adds a rule that
  allows the same tool from then on.
  """
  @spec respond_approval(id(), String.t(), :approve | :deny, keyword()) :: :ok | {:error, :unknown_request}
  def respond_approval(id, request_id, decision, opts \\ []) when decision in [:approve, :deny],
    do: GenServer.call(via(id), {:approval, request_id, decision, Map.new(opts)})

  @doc "Asks the running turn to stop at its next step."
  @spec interrupt(id()) :: :ok | {:error, :no_active_turn}
  def interrupt(id), do: GenServer.call(via(id), :interrupt)

  @doc "The thread as it stands: status, waiting requests, decisions, context records and the Session."
  @spec snapshot(id()) :: map()
  def snapshot(id), do: GenServer.call(via(id), :snapshot)

  @doc "Sends every later event of the thread to `pid` as `{:stratta_loop_event, event}`."
  @spec subscribe(id(), pid()) :: :ok
  def subscribe(id, pid \\ self()), do: GenServer.call(via(id), {:subscribe, pid})

  @doc "Returns when no turn is running."
  @spec await_idle(id(), timeout()) :: :ok
  def await_idle(id, timeout \\ 30_000), do: GenServer.call(via(id), :await_idle, timeout)

  @doc "Stops the thread's process. What is on disk stays."
  @spec stop(id()) :: :ok
  def stop(id), do: GenServer.stop(via(id), :normal)

  @impl true
  def init(opts) do
    id = Map.fetch!(opts, :id)
    data_dir = opts[:data_dir]

    state = %{
      id: id,
      cwd: opts |> Map.fetch!(:cwd) |> Path.expand(),
      model: Map.fetch!(opts, :model),
      client: opts[:client],
      options: opts[:options] || %{},
      limits: opts[:limits],
      window: opts[:window],
      policy: opts[:policy] || Policy.default(),
      budget: opts[:budget] || %{},
      system_prompt: opts[:system_prompt],
      agent: instantiate(id, Store.load_session(data_dir, id)),
      sinks: List.wrap(opts[:sink]),
      status: :idle,
      turn: nil,
      event_seq: Store.last_event_n(data_dir, id),
      pending: %{},
      decisions: [],
      assemblies: [],
      instructions_digest: nil,
      waiters: [],
      entries: :ets.new(:stratta_loop_entries, [:set, :public]),
      data_dir: data_dir
    }

    {:ok, state}
  end

  @impl true
  def handle_call({:input, _text}, _from, %{status: status} = state) when status != :idle,
    do: {:reply, {:error, :busy}, state}

  def handle_call({:input, text}, _from, state) do
    instructions = Instructions.build(state.cwd, extra: state.system_prompt)
    turn_id = "turn-#{state.event_seq + 1}"
    flag = :atomics.new(1, [])

    state =
      state
      |> publish(:input_accepted, %{"text" => text}, turn_id)
      |> report_instructions(instructions, turn_id)
      |> publish(:turn_started, %{}, turn_id)

    request = request(state, text, instructions)
    context = context(state, turn_id, flag)
    agent = state.agent

    task =
      Task.Supervisor.async_nolink(Stratta.Loop.TurnSupervisor, fn ->
        evaluate(agent, request, context)
      end)

    turn = %{id: turn_id, ref: task.ref, flag: flag, first_event: state.event_seq}
    {:reply, {:ok, turn_id}, %{state | turn: turn, status: :running}}
  end

  def handle_call({:authorize, turn_id, request}, from, %{turn: %{id: turn_id}} = state) do
    asked_at = now_ms()

    case Policy.decide(state.policy, Map.take(request, [:kind, :tool, :inside])) do
      {:allow, rule} ->
        {:reply, :allow, decided(state, request, :allow, "rule:" <> rule, nil, asked_at)}

      {:deny, rule} ->
        {:reply, {:deny, "refused by rule #{rule}"}, decided(state, request, :deny, "rule:" <> rule, nil, asked_at)}

      {:ask, rule} ->
        request_id = "perm-#{state.event_seq + 1}"
        state = publish(state, :approval_requested, Events.approval_requested(request, rule), turn_id, request_id)
        waiting = %{from: from, request: request, rule: rule, asked_at: asked_at, evidence_to: state.event_seq}
        {:noreply, %{state | pending: Map.put(state.pending, request_id, waiting), status: :awaiting_approval}}
    end
  end

  def handle_call({:authorize, _stale_turn, _request}, _from, state),
    do: {:reply, {:deny, "the turn this call belongs to has ended"}, state}

  def handle_call({:approval, request_id, decision, opts}, _from, state) do
    case Map.pop(state.pending, request_id) do
      {nil, _pending} ->
        {:reply, {:error, :unknown_request}, state}

      {waiting, pending} ->
        by = "operator:" <> to_string(opts[:actor] || "operator")
        state = %{state | pending: pending}
        state = if decision == :approve and opts[:always], do: always_allow(state, waiting.request), else: state

        state =
          state
          |> publish(
            :approval_resolved,
            Events.approval_resolved(decision, by, opts[:reason]),
            state.turn.id,
            request_id
          )
          |> decided(waiting.request, answer(decision), by, request_id, waiting.asked_at, waiting.evidence_to)

        GenServer.reply(waiting.from, verdict(decision, opts[:reason]))
        status = if map_size(pending) == 0, do: :running, else: :awaiting_approval
        {:reply, :ok, %{state | status: status}}
    end
  end

  def handle_call(:interrupt, _from, %{turn: nil} = state), do: {:reply, {:error, :no_active_turn}, state}

  def handle_call(:interrupt, _from, state) do
    :atomics.put(state.turn.flag, 1, 1)

    state =
      Enum.reduce(state.pending, state, fn {request_id, waiting}, acc ->
        GenServer.reply(waiting.from, {:deny, "the operator stopped the turn"})

        acc
        |> publish(:approval_resolved, Events.approval_resolved(:deny, "interrupt"), acc.turn.id, request_id)
        |> decided(waiting.request, :deny, "interrupt", request_id, waiting.asked_at, waiting.evidence_to)
      end)

    {:reply, :ok, %{state | pending: %{}, status: :running}}
  end

  def handle_call(:snapshot, _from, state) do
    snapshot = %{
      id: state.id,
      cwd: state.cwd,
      model: state.model,
      status: state.status,
      turn_id: state.turn && state.turn.id,
      event_seq: state.event_seq,
      policy: state.policy,
      pending:
        for {request_id, waiting} <- state.pending do
          %{request_id: request_id, title: waiting.request.effect.title, kind: waiting.request.kind, rule: waiting.rule}
        end,
      decisions: Enum.reverse(state.decisions),
      assemblies: Enum.reverse(state.assemblies),
      session: Map.get(state.agent.state, :session)
    }

    {:reply, snapshot, state}
  end

  def handle_call({:subscribe, pid}, _from, state), do: {:reply, :ok, %{state | sinks: state.sinks ++ [pid]}}

  def handle_call(:await_idle, _from, %{status: :idle} = state), do: {:reply, :ok, state}
  def handle_call(:await_idle, from, state), do: {:noreply, %{state | waiters: [from | state.waiters]}}

  @impl true
  def handle_info({:loop_event, turn_id, type, payload}, %{turn: %{id: turn_id}} = state) do
    state = publish(state, type, payload, turn_id)

    state =
      if payload["kind"] == "context_assembly",
        do: %{state | assemblies: Enum.take([payload | state.assemblies], @kept_assemblies)},
        else: state

    {:noreply, state}
  end

  def handle_info({:loop_event, _stale_turn, _type, _payload}, state), do: {:noreply, state}

  def handle_info({ref, result}, %{turn: %{ref: ref}} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, finish(state, result)}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{turn: %{ref: ref}} = state) do
    {:noreply, finish(state, {:crashed, reason})}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp evaluate(agent, request, context) do
    case Agent.cmd(agent, Agent.request_signal!(request), context: context) do
      {:ok, next, directives} ->
        case Enum.find(directives, &match?(%Jido.Agent.Directive.Reply{}, &1)) do
          %{signal: %{data: reply}} -> {:ok, next, reply}
          nil -> {:error, "the Flow returned no reply"}
        end

      {:error, error} ->
        {:error, error}
    end
  end

  defp finish(state, result) do
    turn_id = state.turn.id

    state =
      case result do
        {:ok, agent, %{status: :completed} = reply} ->
          Store.save_session(state.data_dir, state.id, Map.get(agent.state, :session))
          stopped = get_in(reply, [:reasoning, :stopped])
          type = if stopped, do: :turn_interrupted, else: :turn_completed
          payload = if stopped, do: %{"error" => to_string(reply.output), "stopped" => to_string(stopped)}, else: %{}
          publish(%{state | agent: agent}, type, Map.merge(summary(reply), payload), turn_id)

        {:ok, agent, reply} ->
          Store.save_session(state.data_dir, state.id, Map.get(agent.state, :session))
          payload = Map.put(summary(reply), "error", "#{reply.reason_code}: #{reply.reason}")
          publish(%{state | agent: agent}, :turn_failed, payload, turn_id)

        {:error, error} ->
          publish(state, :turn_failed, %{"error" => describe(error)}, turn_id)

        {:crashed, reason} ->
          publish(state, :turn_failed, %{"error" => "the turn crashed: " <> inspect(reason, limit: 8)}, turn_id)
      end

    for waiter <- state.waiters, do: GenServer.reply(waiter, :ok)
    %{state | turn: nil, status: :idle, pending: %{}, waiters: []}
  end

  defp summary(reply) do
    %{
      "model_calls" => reply.model_calls,
      "tool_calls" => reply.tool_calls,
      "tool_errors" => reply.tool_errors,
      "thread_rev" => reply.thread_rev
    }
  end

  defp request(state, text, instructions) do
    %{input: text, instructions: instructions.text, model: state.model, options: state.options}
    |> put_some(:limits, state.limits)
    |> put_some(:context, state.window)
  end

  defp context(state, turn_id, flag) do
    thread = self()

    stratta = %{
      cwd: state.cwd,
      thread_id: state.id,
      turn_id: turn_id,
      policy: state.policy,
      budget: state.budget,
      entries: state.entries,
      interrupt: flag,
      authorize: fn request -> GenServer.call(thread, {:authorize, turn_id, request}, :infinity) end,
      emit: fn type, payload -> send(thread, {:loop_event, turn_id, type, payload}) end
    }

    put_some(%{stratta: stratta}, :jido_ai_inference_client, state.client)
  end

  defp report_instructions(%{instructions_digest: digest} = state, %{digest: digest}, _turn_id), do: state

  defp report_instructions(state, instructions, turn_id) do
    payload = %{
      "kind" => "instructions",
      "digest" => instructions.digest,
      "bytes" => byte_size(instructions.text),
      "parts" =>
        Enum.map(instructions.parts, &%{"name" => &1.name, "source" => &1.source, "bytes" => &1.bytes, "sha" => &1.sha})
    }

    publish(%{state | instructions_digest: instructions.digest}, :provider_event, payload, turn_id)
  end

  defp always_allow(state, request) do
    rule = %{
      name: "always-#{request.tool}-#{length(state.policy) + 1}",
      answer: :allow,
      tool: request.tool,
      kind: request.kind,
      inside: true
    }

    payload = %{"kind" => "rule_added", "rule" => rule.name, "tool" => rule.tool, "answer" => "allow", "inside" => true}
    publish(%{state | policy: Policy.add(state.policy, rule)}, :provider_event, payload, state.turn.id)
  end

  defp decided(state, request, answer, by, request_id, asked_at, evidence_to \\ nil) do
    answered_at = now_ms()

    decision = %{
      turn_id: state.turn.id,
      request_id: request_id,
      tool: request.tool,
      tool_call_id: request.tool_call_id,
      title: request.effect.title,
      kind: request.kind,
      inside: request.inside,
      answer: answer,
      by: by,
      asked_at_ms: asked_at,
      answered_at_ms: answered_at,
      waited_ms: answered_at - asked_at,
      evidence: %{from: state.turn.first_event + 1, to: evidence_to || state.event_seq}
    }

    state = %{state | decisions: [decision | state.decisions]}

    if request_id do
      state
    else
      payload = %{
        "kind" => "decision",
        "tool" => decision.tool,
        "toolCallId" => decision.tool_call_id,
        "answer" => Atom.to_string(answer),
        "by" => by,
        "evidence" => %{"from" => decision.evidence.from, "to" => decision.evidence.to}
      }

      publish(state, :provider_event, payload, state.turn.id)
    end
  end

  defp publish(state, type, payload, turn_id, request_id \\ nil) do
    event = %Event{
      type: type,
      session_id: state.id,
      turn_id: turn_id,
      request_id: request_id,
      sequence: state.event_seq + 1,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      payload: payload
    }

    Store.append_event(state.data_dir, state.id, event)

    for sink <- state.sinks do
      case sink do
        pid when is_pid(pid) -> send(pid, {:stratta_loop_event, event})
        fun when is_function(fun, 1) -> fun.(event)
      end
    end

    %{state | event_seq: event.sequence}
  end

  defp instantiate(id, nil), do: Agent.instantiate!(id: id)
  defp instantiate(id, session), do: Agent.instantiate!(id: id, state: %{session: session})

  defp answer(:approve), do: :allow
  defp answer(:deny), do: :deny

  defp verdict(:approve, _reason), do: :allow
  defp verdict(:deny, nil), do: {:deny, "refused by the operator"}
  defp verdict(:deny, reason), do: {:deny, "refused by the operator: #{reason}"}

  defp describe(%{__exception__: true} = error), do: Exception.message(error)
  defp describe(error) when is_binary(error), do: error
  defp describe(error), do: inspect(error, limit: 8)

  defp put_some(map, _key, nil), do: map
  defp put_some(map, key, value), do: Map.put(map, key, value)

  defp now_ms, do: System.system_time(:millisecond)
end
