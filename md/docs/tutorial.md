# How a harness is built: the Stratta loop, piece by piece

This tutorial explains how a coding agent's harness works by walking through one: the loop in this repository. It is written for the operator of Stratta. It assumes you know what Stratta does today and nothing about how a model is driven turn by turn.

Every code block marked with a file name is copied from that file, and `bin/check_excerpts.py` fails if one stops matching. Section 26 lists what else is checked and what is not.

**How to read it.** Parts 1 to 3 teach the general ideas (the loop, tool calls, control, context) using this code as the example. Part 4 is the graph. Part 5 is how the loop reaches Stratta and what it would give Stratta. Each lab is a command you can run; none of them calls a model or leaves the machine.

**Setup for the labs.** Elixir 1.19 on OTP 28, the versions Stratta uses.

```sh
mix deps.get
mix test
```

---

## Part 1. What a harness is

### 1. Three ways Stratta can relate to an agent

Stratta's plans name three relations between Stratta and what an agent knows.

- **Session.** Stratta starts a vendor's agent program (Claude Code, Codex) and talks to it over a protocol. The program keeps the conversation, decides what the model sees, and runs the tools. Stratta sees events and answers permission requests. This is Stratta today.
- **Request.** Stratta starts the same program for one prompt and lets it exit (`claude -p`). The program still owns everything inside the run. Stratta owns what goes in and reads what comes out.
- **Loop.** Stratta calls a model itself, turn by turn. It keeps the conversation, builds every request, and runs every tool. Nothing is hidden from it, and nothing is done for it.

A **harness** is the program around a model that makes it an agent: it keeps the conversation, offers tools, runs them, and decides what the model sees. In the first two relations the vendor's program is the harness. In the third, Stratta is. This repository is a harness for the third relation, small enough to read.

### 2. A model is a function from messages to one message

A model takes a list of **messages** and returns one more. Each message has a **role**:

- `system`: the instructions. Who the model is here, the rules, the environment.
- `user`: what the operator said.
- `assistant`: what the model said, or which tools it asked for.
- `tool`: the result of one tool call.

Two facts shape everything else.

1. **The model keeps nothing between calls.** A conversation exists only because the harness sends the whole list again each time, with the new message at the end. What the model "remembers" is exactly what the harness chose to send.
2. **The list has a size limit and a price.** The limit is the **context window**, counted in **tokens** (pieces of words). Every token sent is paid for on every call, so a long conversation costs more per step than a short one.

The list that is sent for one call is that call's **context**. Deciding what goes in it is **context engineering** (Part 3).

### 3. The loop

A model cannot read a file or run a command. It can only say, in its reply, that it wants a tool run. The harness runs it and sends the result back as a `tool` message. The model then replies again. This repeats until the model replies with plain text and asks for nothing. That repetition is **the loop**:

```
send the context to the model
  the reply asks for tools?  run them, add the results, go round again
  the reply is plain text?   the turn is over
```

One trip from the operator's message to the final answer is a **turn**. One trip round the loop is a **model call** and the **tool round** that follows it.

**Lab 1. Watch a turn.**

```sh
mix loop.demo "add a note about this request"
```

A scripted stand-in plays the model, so the same thing happens every time. The output is the turn's events, numbered:

```
[  1] operator add a note about this request
[  2] system   instructions 71ac500be41a: role 331b, rules 532b, environment 103b
[  4] context  call 1: 2 messages, 999 bytes, entries [0]
[  5] model    I will look at the workspace first.
[  7] tool     List files in .
[  8] rule     allow list_files by rule:read-inside-folder
[ 10] result   completed: README.md
[ 11] context  call 2: 4 messages, 1107 bytes, entries [0, 2, 4]
...
[ 21] tool     Create STRATTA_DEMO.md
[ 22] ASK      Create STRATTA_DEMO.md  (perm-22, rule edit-asks)
[ 23] answer   approve by operator:demo
```

Read it against the loop above. `context` is the list being sent. `model` is the reply. `tool` is a call the model asked for. `rule` or `ASK` is the harness deciding whether to run it. `result` goes back into the next `context`, which is why call 2 has 4 messages where call 1 had 2.

### 4. A tool call, exactly

A **tool** is four things: a name, a description, a schema for its arguments, and a function. The first three are sent to the model with every call. The function never leaves the harness.

<!-- from: lib/stratta/loop/tools/edit_file.ex -->
```elixir
  use Jido.Action,
    name: "edit_file",
    description:
      "Replace an exact piece of text in a file. old_text must occur exactly once; include enough surrounding text to make it unique.",
    schema:
      Joi.object(%{
        path: Joi.string(description: "File to edit, relative to the workspace root"),
        old_text: Joi.string(description: "The exact text to replace"),
        new_text: Joi.string(description: "The text to put in its place")
      })
```

The description and the three field descriptions are the only documentation the model gets. They are part of the prompt. A vague description produces wrong calls as surely as a vague instruction does.

When the model wants the tool, its reply carries a **tool call**: the tool's name, an id, and arguments as JSON. The harness checks the arguments against the schema, runs the function, and adds a `tool` message carrying the same id. The id is how the model matches a result to its request.

When a tool fails, the failure is also a result. The model reads "old_text was not found" and tries again with more text. A harness that hides errors from the model takes away its way of correcting itself.

The loop has seven tools: `list_files`, `read_file`, `search`, `edit_file`, `write_file`, `run_command` and `recall_entry` (section 15).

### 5. Where Jido comes in

Jido 3 is an Elixir library for agents. The loop uses these parts of it:

- An **Agent** is a value, not a process. It holds state, including the conversation.
- A **Signal** is a message to an Agent. A `jido.ai.request` Signal starts a turn.
- A **Flow** is a graph of steps that says what a turn does. Each step is an **Action**: a named function with a schema.
- A **Session** holds a **Thread**: the append-only list of everything that happened (each message, each model attempt, each tool attempt, the outcome of each turn). Each item is an **entry** with a sequence number.

Jido ships a ready-made Flow, `Jido.AI.Reasoning.ReAct`. Reading its source shows it is sized for short assistant tasks: at most 16 model calls and 8 tool rounds a turn, input over 2,000 characters refused, and a denied tool call ends the whole turn. A coding turn needs more of each and needs a denial to be something the model can recover from.

So the loop has its own Flow. It keeps Jido's Actions for the parts that need no change and replaces two.

<!-- from: lib/stratta/loop/flow.ex -->
```elixir
    step "begin", action: Begin, params: %{turn: result("start_request")}

    iterate "loop" do
      state(Joi.map(), initial: result("begin"))
      action(Advance)
      params(%{state: state()})
      update(body_result())
      while(state(:done) == false)
      max_iterations(201)
    end

    step "finalize", action: FinalizeTurn, params: %{outcome: result("loop", [:state, :decision, :output])}
```

`iterate` is the loop of section 3. `Advance` is one trip round it. `max_iterations(201)` is a backstop; the working limit is 60 model calls a turn, set in the same file and changeable per thread.

### 6. One trip round the loop

<!-- from: lib/stratta/loop/actions/advance.ex -->
```elixir
  defp model_round(turn, context) do
    with {:ok, %{turn: turn, context: model_context}, e1} <- exec(AssembleContext, %{turn: turn}, context),
         {:ok, %{turn: turn, context: completed, outcome: outcome}, e2} <-
           exec(CallModel, %{turn: turn, context: model_context}, context),
         {:ok, guard, e3} <- exec(GuardOutput, %{turn: turn, outcome: outcome}, context),
```

In order, one pass does this:

| Step | Whose code | What it does |
| --- | --- | --- |
| `AssembleContext` | this repo | builds the messages for this call and records what went in (Part 3) |
| `CallModel` | Jido | sends them to the model |
| `GuardOutput` | Jido | refuses a reply that is too long or asks for more than four tools at once |
| `RecordModelAttempt` | Jido | writes the attempt to the Thread |
| `DetectToolCycle` | Jido | notices the model repeating the same call |
| `DecideNext` | Jido | finish, call the model again, or run tools |
| `ToolRound` | this repo | asks the gate about each call, runs what is allowed (Part 2) |

The two rows marked "this repo" are where a harness has its character. Everything a vendor's agent does differently from another vendor's is in those two places: what the model is shown, and what happens between "the model asked" and "it ran".

---

## Part 2. Control

### 7. Saying what a call would do before it runs

A permission prompt that shows what the model *says* it will do is worth little. The model writes the arguments; a description written by the same model is not evidence.

So each tool here has a second function, `effect/2`. It takes the arguments that will actually run, reads the disk, changes nothing, and returns what the call would do.

<!-- from: lib/stratta/loop/tool.ex -->
```elixir
  @type effect :: %{
          kind: kind(),
          title: String.t(),
          paths: [Workspace.resolved()],
          command: String.t() | nil,
          diffs: [diff()]
        }
```

The **effect** has a kind (`read`, `search`, `edit` or `execute`), the paths it touches with whether each is inside the thread's folder, and for an edit the text before and after. It is computed by the harness, not written by the model. The policy matches on it and the operator is shown it.

Whether a path is inside the folder is decided after following symbolic links, so a link inside the folder that points outside counts as outside.

### 8. The gate and its rules

Between the model asking and the tool running stands **the gate**. It answers each call with allow, deny, or ask. The answers come from **rules**, and a rule is data:

<!-- from: lib/stratta/loop/policy.ex -->
```elixir
  def default do
    [
      %{name: "outside-folder", answer: :deny, inside: false},
      %{name: "read-inside-folder", answer: :allow, kind: [:read, :search], inside: true},
      %{name: "edit-asks", answer: :ask, kind: :edit},
      %{name: "shell-asks", answer: :ask, kind: :execute}
    ]
  end
```

Three properties of how they are read matter more than the rules themselves:

<!-- from: lib/stratta/loop/policy.ex -->
```elixir
    case Enum.find(matches, &(&1.answer == :deny)) || List.first(matches) do
      nil -> {:ask, "no-rule"}
      rule -> {rule.answer, rule.name}
    end
```

1. **A deny anywhere wins.** A rule added later cannot open what an earlier rule closed.
2. **No match means ask.** The absence of a rule is never permission.
3. **Every answer names its rule.** `allow list_files by rule:read-inside-folder` in Lab 1 is this. An automatic answer that cannot say why it was given cannot be audited.

**Lab 2. The rules, and proof the tests can fail.**

```sh
mix test test/policy_test.exs
bin/control.py no-rule-allows
```

The second command changes "no match means ask" to "no match means allow", runs the same tests, and puts the file back. It should print `CAUGHT`. A test that still passed with the rule broken would not be testing the rule.

### 9. Asking the operator

When a rule says ask, the turn has to wait for a person. This is the part that needs a process.

A turn here is a plain function call: `Agent.cmd` evaluates the Flow and returns. A function cannot wait for a person on its own. So each thread is a process (`Stratta.Loop.Thread`), the turn runs in a task beside it, and the thread hands the turn three things to call back with:

<!-- from: lib/stratta/loop/gate.ex -->
```elixir
  A turn runs as a pure evaluation of the Flow, so it holds no process of its
  own to talk to. The thread puts three things into the Action context under
  `:stratta`, and these functions read them: `:authorize`, a function that
  answers whether a tool call may run; `:emit`, a function that reports an
  event; and `:interrupt`, a flag the operator can raise.
```

When the gate must ask, `:authorize` calls the thread and blocks. The thread publishes a permission request and holds the caller until someone answers. Then the tool round goes on:

<!-- from: lib/stratta/loop/actions/tool_round.ex -->
```elixir
        case Gate.authorize(request(resolved, effect), context) do
          :allow ->
            if describe(resolved, context).diffs == effect.diffs do
              Gate.emit(context, :tool_call, Events.tool_call(resolved, effect, "in_progress"))
              execute(resolved, context)
            else
              refusal(:stale_request, "the files changed after this call was shown, so it was not run")
            end

          {:deny, reason} ->
            refusal(:permission_denied, reason)
        end
```

Four behaviours follow from this code. Each has a test and a seeded fault.

- **A denial is a result, not the end.** The model receives "refused" with the reason as the tool's result and carries on. It can choose another way or stop and say what it needs.
- **What was approved is what runs.** After the operator allows an edit, the effect is computed again. If the file changed while the request waited, the diff the operator saw is no longer what would happen, so the call is refused.
- **"Always" becomes a named rule.** Answering always adds a rule such as `always-edit_file-5` to the thread's rules, and the event log records that it was added. Later calls of that tool are allowed by that rule and say so.
- **Stopping keeps the work.** An interrupt answers any waiting request with a denial and ends the turn. The turn's messages stay in the conversation, so the next turn knows what was already done.

With nobody attending (no `:authorize` function), a rule that says ask becomes a denial. The loop never guesses yes.

### 10. Events

Everything the loop does is reported as an **event**: the operator's input, each piece of model text, each tool call and result, each permission request and answer, the end of the turn. Events are numbered from 1 in each thread and, when the thread has a data folder, appended to `events.jsonl`, one JSON object a line.

The events are written in the shape Stratta already reads. The proof is a test that takes Stratta's own `timeline.ex`, unmodified, and folds a loop thread's events through it:

```sh
mix test test/timeline_test.exs
```

The result is the items Stratta's app and terminal client draw: a user message, assistant text, tool calls with their diffs, an approval with its letter, a turn end. The copy of the file is pinned by checksum to the Stratta commit it came from.

### 11. Decisions with evidence

Each answer the gate gives is kept as a **decision**: which tool, what it was called, the answer, who gave it (`rule:<name>`, `operator:<who>` or `interrupt`), how long it waited, and the range of event numbers that were on record when it was asked. That range is the decision's evidence: what a person could have seen before answering.

This is the piece of Stratta's plans (decision records, claim graph) that the loop gets for free, because the gate and the event log are in the same program.

---

## Part 3. Context engineering

### 12. The context is rebuilt for every call

Section 2 said the model keeps nothing. So before every model call the harness answers one question from scratch: of everything that has happened in this thread, what does the model see now?

The easy answer is "all of it". It works until it does not:

- **It stops fitting.** One large file read is thousands of tokens. A turn that reads twenty files does not fit.
- **It costs more each step.** The whole list is sent again on every call, so step 40 pays for steps 1 to 39 again.
- **The model gets worse.** A model's attention is spread over what it is sent. Old tool output that no longer matters dilutes what does. Practitioners call this **context rot**.

Context engineering is the work of sending less without losing what matters. The common moves are:

| Move | What it does | In this loop |
| --- | --- | --- |
| Stable instructions | keep the start of every request identical so the provider can cache it | built (section 13) |
| Clearing old tool results | replace stale results with a short note | built (section 15) |
| Lossless pointers | a note says where the full text is, and a tool fetches it | built (section 15) |
| Recording the assembly | keep what was sent for each call | built (section 16) |
| Compaction | replace old conversation with a model-written summary | not built (section 17) |
| Notes | the model keeps its own notes file outside the context | not built |
| Sub-agents | a side task runs in its own context and returns a summary | not built |
| Retrieval | fetch only what the next step needs | the tools do this; nothing more |

### 13. Instructions, in parts

The `system` message is assembled from named parts in a fixed order:

1. `role`: who the model is here.
2. `rules`: how to work (paths are relative, read before you edit, what a refusal means).
3. `project`: the folder's own `AGENTS.md` or `CLAUDE.md`, when it has one.
4. `thread`: anything the operator set for this thread.
5. `environment`: the folder, the platform, the date, the git branch.

The order is from what changes least to what changes most. Providers can **cache** the start of a request: if the first N tokens are the same as last time, they are charged at a fraction of the price. One changed character near the top throws the cache away for everything after it. So the date is given to the day, not the second, and it goes last.

Each part has a checksum, and so does the whole. When the instructions change between turns, the thread reports an event naming the parts. In Lab 1 this is line 2: `instructions 71ac500be41a: role 331b, rules 532b, environment 103b`.

### 14. From the Thread to messages

The Thread holds everything. The messages for a call are a **projection** of it: a view computed each time, by Jido's `Projection`. Two of its rules matter here.

- A tool request with no result, or a result with no request, is left out. Providers reject a conversation where the two do not pair up.
- The messages of a turn that ended as failed or blocked are left out of later calls.

The second rule is right for a turn whose model call failed: half a turn would confuse the next one. It is wrong for a coding turn the operator stopped half way, because the files it changed are still changed. So in this loop a turn stopped by the operator or by a limit ends as completed, with a note saying why it stopped, and its messages stay. Section 9's "stopping keeps the work" is this choice.

### 15. Shaping: sending less, losing nothing

When the projected messages are over the thread's **budget**, two **shaping** steps run, in order, and only for as long as the messages are still over.

1. **Supersede reads.** If a file was read and later read again or edited, the older copy of its text is stale. It is replaced by a stub.
2. **Stub old results.** Large tool results outside the most recent few are replaced by stubs, oldest first.

A **stub** is a short note in place of a tool result's body:

<!-- from: lib/stratta/loop/context/shaping.ex -->
```elixir
      %{
        "status" => "set_aside",
        "note" => why,
        "tool" => message.name,
        "entry" => seq(message),
        "recall" => "call recall_entry with this entry number to read the full result"
      }
```

Three design choices are in that note.

- **No message is removed.** The request and result still pair up, and the model can see that something was there and what it was.
- **The Thread is not touched.** Shaping changes one call's view. The full text is still in the Thread, and the `recall_entry` tool returns it by entry number. Nothing is lost; it is one tool call away.
- **The steps are plain functions.** The same Thread and budget always give the same messages. No model is asked to decide what to forget, so the result can be tested exactly.

**Lab 3. Make it shape.**

```sh
mix test test/context_test.exs
bin/control.py older-read-not-superseded set-aside-result-is-lost
```

The tests set a budget of 1,500 bytes so that two reads of one file go over it, then check that the model's third call sees the older read as a stub and the newer one in full, and that `recall_entry` returns the original.

### 16. The record of each call

Every model call reports a **context assembly**: which Thread entries went in, which were left out and why, which shaping steps ran and what each stubbed, and the size by role. Lab 1 prints one line of it per call:

```
[ 11] context  call 2: 4 messages, 1107 bytes, entries [0, 2, 4]
```

This is the capability no session-relation thread can have. When an agent makes a mistake, there are two different explanations: it was never shown the fact, or it was shown the fact and did not use it. With a vendor's agent you cannot tell which, because you cannot see what it sent. Here the record says.

### 17. What is not built

- **Compaction.** When shaping is not enough, the usual next step is to ask a model to summarise the older part of the conversation and send the summary in its place. It is not built, because a summary is model-written text standing in for the record, and this loop so far sends nothing a model wrote without marking it. Section 20 says where it would go.
- **Notes and sub-agents.** Both move work out of the main context: notes into a file the model maintains, sub-agents into a second conversation that returns only its conclusion. Neither is built.
- **Token counts.** Budgets here are in bytes, which are exact and free to count. Tokens are what the provider charges for, and counting them needs the provider's tokenizer.
- **Prompt caching.** The instructions are ordered for it, and the Flow has the switch. It has not been run against a provider.

---

## Part 4. The graph

### 18. The record is already a graph

The Thread is a list, but what happened has more structure than a list. A result belongs to the request that asked for it. An answer rests on the results before it. Two reads touch the same file. `Stratta.Loop.Graph` builds that structure from a thread's Session and decisions.

Points:

- an **entry**: one message (the operator's, the model's, or a tool result)
- a **file**: a path that was read or written
- a **decision**: one answer from the gate

Lines, each pointing from the later thing to what it rests on:

| Line | From | To |
| --- | --- | --- |
| `answers` | a model message | the operator's message of that turn |
| `follows` | a model message | the tool results it was given |
| `result_of` | a tool result | the model message that asked |
| `reads`, `writes` | a tool result | a file |
| `supersedes` | a later read or edit of a file | an earlier read of it |
| `ruled` | a tool result | the decision that let it run or refused it |
| `about` | a decision | the model message that asked |

Because every line points backwards in time, the graph has no cycles. It is a **DAG**: a directed acyclic graph.

### 19. What the graph is for

Three questions become one function call each.

- **What does this answer rest on?** `Graph.rests_on/2` follows the lines back from the final message to every result, file and decision under it.
- **What is stale?** `Graph.superseded/1` lists the reads that a later read or edit replaced. Shaping's first step is this question asked of the messages.
- **Who allowed this?** From any file, follow `writes` back to the result and `ruled` to the decision.

`mix loop.demo` ends by printing the graph as a Mermaid diagram.

```sh
mix test test/graph_test.exs
```

### 20. Graphs and context together

Putting a graph together with context engineering is not a new idea, and it is not an empty one. Two papers from 2026 do it in the two ways that matter here.

- **A graph of summaries.** One design keeps every original message and builds summaries over them in layers, each summary pointing to what it summarises, so any summary can be expanded back to its sources. The summaries are a DAG over the record.
- **A graph of snapshots.** Another treats a conversation like version control: snapshots and branches form a DAG, and trimming is done by rules that keep the structure intact.

What this loop has is the layer underneath both: the record itself as a graph, with stale reads marked. That is enough for shaping by rule. It is also where compaction would attach, if it is built: a summary would be a new kind of point, written by a model and marked as such, with `summarises` lines to the entries it stands for. The stub's promise (the original is one call away) would carry over unchanged.

What the graph is not: it is not a plan of work, and it is not a graph of agents. Stratta's plans discuss both, and the analysis that goes with this repository says why they are different things.

---

## Part 5. Into Stratta

### 21. The loop as one more agent

Stratta already knows how to run an agent: start a program, speak the **Agent Client Protocol** (ACP) on its standard input and output. ACP is JSON-RPC, one message a line. The exchange for one turn is short:

```
client → initialize                 agent → capabilities
client → session/new {cwd}          agent → {sessionId}
client → session/prompt {text}
                                    agent → session/update   (text, tool calls, results; many)
                                    agent → session/request_permission {toolCall, options}
client → {outcome: selected, optionId}
                                    agent → {stopReason: end_turn}
```

`Stratta.Loop.ACP` speaks the agent's side. A session is a loop thread, a prompt is a turn, events go out as updates, and a permission request waits for the client's answer exactly as section 9 described. `bin/stratta-loop-acp` starts it.

So to Stratta the loop is a provider like any other. The thread server, the timeline, the app and the terminal client need no change.

### 22. The adapter file

Stratta learns about a provider from an **adapter**: a module that says what program to run and what it can do. The loop's adapter is `for-stratta/core/lib/stratta/loop_adapter.ex`, to be added to Stratta. Its core is this:

<!-- from: for-stratta/core/lib/stratta/loop_adapter.ex -->
```elixir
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
```

The whole change to Stratta is that file, a few lines in `application.ex` that register it when the program is found, and a test. It is saved as `for-stratta/loop-provider.patch`.

**Lab 4. The loop inside Stratta.**

```sh
for-stratta/check.sh /path/to/your/stratta --control
```

This copies your Stratta checkout, applies the patch to the copy, and runs Stratta's own gate with the loop installed and without. With `--control` it also seeds two faults and shows Stratta's tests catch them. Your checkout is not changed.

### 23. What owning the loop gives Stratta

Each line is something that is impossible or indirect while a vendor's program is the harness.

- **It can see what the model was sent.** The context assembly of every call (section 16).
- **It decides what the model is sent.** Shaping, instructions, and later anything else, by Stratta's rules.
- **It sees every tool call before it runs, described by Stratta.** A vendor's agent raises a permission request when it chooses to; here nothing runs that the gate did not answer for.
- **A denial can be recovered from.** The model is told and continues (section 9).
- **Policy is one set of rules for every model.** The same rules whichever provider answers.
- **The tools are Stratta's.** A tool can be added, removed or wrapped per thread. Section 24 is an example.
- **Any model.** Whatever ReqLLM can call, with nothing else changed.
- **The record is Stratta's own.** The Thread, the events and the decisions are files Stratta wrote, not a vendor's session store.

And what it costs:

- **It must be as good as the vendors' harnesses to be worth using for real work.** Theirs have years of tuning in prompts and tools. This one has seven tools and a page of instructions.
- **It pays differently.** Sessions and requests run on the agent's own sign-in, which for most people is a subscription. A loop calls the provider's API. As read in November 2026, Anthropic's guidance is that a product built on its models uses an API key, billed by use, and some of its plans include monthly API credit. The analysis has the sources and dates. Check them before relying on this.
- **Jido 3 is a beta.** This is built against one commit of it.

### 24. Tidewave

Tidewave is a tool for web projects that gives a coding agent access to the running application: evaluate code in it, read its logs, query its database, look up the documentation of the exact versions in use. It offers these as tools over MCP at an endpoint inside the app.

There are three places it could meet Stratta. None is built.

1. **As tools for the loop.** A loop thread working on a Phoenix project could be given Tidewave's tools beside its own seven. Because the loop owns its tools, each would pass through the gate with an effect: reading logs is a read, evaluating code is an execute and would ask. With a vendor's agent the agent calls such tools itself and Stratta sees only what the agent chooses to ask about.
2. **On Stratta itself, while developing it.** Stratta's app is a Phoenix application. With Tidewave added as a development dependency, any agent working on Stratta could inspect the running daemon. If the loop ran inside that same node, the same access would show a thread's Session, decisions and context assemblies live.
3. **As a client.** Tidewave's own interface drives agents over ACP. The loop speaks ACP, so in principle it could be driven from there. This has not been tried.

There is also a lesson rather than a link. Tidewave's author has argued that tools fetched on request through MCP are limited, and that owning the loop lets a product push the right context to the model at the right moment. That is the case for the loop relation, made by someone else.

### 25. Prior art, briefly

- **pi** shows how small a capable coding harness can be: four tools and a short system prompt.
- **Pixir** is an Elixir and OTP coding-agent runtime that already speaks ACP. Stratta could run it today as a session-relation agent, with no code from this repository.
- **Opal** and **Alloy** are Elixir agent harness libraries, the second with a compactor.
- **T3 Code** is the closest thing to Stratta's first relation: a control plane over other people's agents, on the user's own sign-ins.

Stratta's working rules prefer a tool that exists to one built here. The analysis sets these against the loop and says what would have to be measured for building one to be the right call.

---

## Part 6. What is checked, and how

### 26. Checks

| Claim | Check | Control |
| --- | --- | --- |
| The loop's behaviour in Parts 1 to 4 | `mix test` (82 tests) | `bin/control.py`: 14 seeded faults, each must make its tests fail |
| A loop thread draws in Stratta | `test/timeline_test.exs`, against Stratta's own `timeline.ex` | `tool-call-key-misspelled` |
| The loop runs as a provider inside Stratta | `for-stratta/check.sh` (Stratta's gate, 28 tests) | `--control`: a program that is not an agent; a loop with its gate removed |
| The code excerpts in this tutorial | `bin/check_excerpts.py` | a changed excerpt fails it |
| Warnings and formatting | `mix compile --warnings-as-errors`, `mix format --check-formatted` | none |

The reports of the runs are in `md/tested/`.

**Not checked.**

- No real model has been called. Every test uses a scripted model. How the instructions and tools perform with a real one is unknown.
- Nothing has been run on macOS, or with dependencies fetched from Hex.
- Prompt caching, token limits and cost limits are passed through to Jido and not exercised.
- The numbers in the lab output above (bytes, checksums) are from one run and will differ on your machine where they depend on paths.

---

## Glossary

- **ACP (Agent Client Protocol).** The protocol between a client such as Stratta and an agent program: JSON-RPC over standard input and output.
- **Action.** In Jido, a named function with a schema. Flow steps and tools are Actions.
- **Adapter.** In Jido.Harness, a module that tells Stratta what program a provider is and what it can do.
- **Agent.** In Jido, a value holding state, including the conversation.
- **Budget.** The size a thread's context is kept under by shaping.
- **Compaction.** Replacing older conversation with a model-written summary.
- **Context.** The list of messages sent for one model call.
- **Context assembly.** The record of what went into one call's context.
- **Context engineering.** Deciding what goes into each context.
- **Context rot.** A model's answers getting worse as its context fills with material that no longer matters.
- **Context window.** The most a model can be sent in one call.
- **DAG.** A directed graph with no cycles.
- **Decision.** One answer from the gate, with who gave it and what was on record.
- **Effect.** What a tool call would do, computed by the harness before it runs.
- **Entry.** One item in a Thread, with a sequence number.
- **Event.** One reported happening in a thread, numbered.
- **Flow.** In Jido, the graph of steps that defines a turn.
- **Gate.** What stands between the model asking for a tool and the tool running.
- **Harness.** The program around a model that makes it an agent.
- **Loop.** Model call, tool round, repeat, until the model asks for nothing.
- **Message.** One item of a context, with a role.
- **Projection.** The view of a Thread that becomes one call's messages.
- **Rule.** Data that answers a kind of tool call: allow, deny or ask.
- **Session.** In Jido, the holder of a Thread. In Stratta's plans, also the first relation to an agent.
- **Shaping.** Rule-based changes to one call's messages when over budget.
- **Stub.** A short note in place of a tool result, naming where the full text is.
- **Thread.** In Jido, the append-only record inside a Session. In this repo, also the process that owns one conversation.
- **Token.** The unit a model's input and output are counted and charged in.
- **Tool.** A name, a description, a schema and a function the harness will run when the model asks.
- **Tool call.** The model's request to run a tool: a name, an id and arguments.
- **Turn.** One operator message and everything the loop does until it answers.
