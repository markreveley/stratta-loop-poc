defmodule Stratta.Loop.Flow do
  @moduledoc """
  The reasoning Flow of a thread whose model loop Stratta owns.

  It has the shape of `Jido.AI.Reasoning.ReAct` and is built from the same
  public Actions, with three differences. Its limits are sized for a coding
  turn. Each model call's context is assembled by
  `Stratta.Loop.Actions.AssembleContext`, which records what went in. Each
  tool call passes through `Stratta.Loop.Actions.ToolRound`, which asks
  `Stratta.Loop.Gate` before anything runs.
  """

  alias Jido.AI.Reasoning.Actions.{FinalizeTurn, StartRequest}
  alias Jido.Joi
  alias Stratta.Loop.Actions.{Advance, Begin}

  use Jido.Flow,
    id: "stratta/loop/flow",
    vsn: 1,
    name: "stratta_loop",
    description: "A model and tool loop for one coding thread, gated and recorded by Stratta",
    schema:
      Joi.object(
        %{
          input: Joi.union([Joi.string(), Joi.list(Joi.map())]),
          instructions: Joi.string() |> Joi.default("You are a coding agent."),
          model: Joi.string(),
          fallback_models: Joi.list(Joi.string()) |> Joi.default([]),
          options: Jido.AI.ModelOptions.schema() |> Joi.default(%{}),
          prompt_cache:
            Joi.object(%{enabled: Joi.boolean() |> Joi.default(false)}, unrecognized_keys: :error)
            |> Joi.default(%{enabled: false}),
          stream: Joi.boolean() |> Joi.default(false),
          context:
            Joi.object(
              %{
                max_messages: Joi.integer(gte: 1, lte: 512) |> Joi.default(256),
                max_bytes: Joi.integer(gte: 1_024, lte: 2_000_000) |> Joi.default(400_000)
              },
              unrecognized_keys: :error
            )
            |> Joi.default(%{max_messages: 256, max_bytes: 400_000}),
          limits:
            Joi.object(
              %{
                model_calls: Joi.integer(gte: 1, lte: 200) |> Joi.default(60),
                tool_calls: Joi.integer(gte: 1, lte: 1_000) |> Joi.default(200),
                retries: Joi.integer(gte: 0, lte: 4) |> Joi.default(1),
                elapsed_ms: Joi.integer(gte: 1) |> Joi.nullable() |> Joi.default(nil),
                total_tokens: Joi.integer(gte: 1) |> Joi.nullable() |> Joi.default(nil),
                total_cost: Joi.number(gte: 0) |> Joi.nullable() |> Joi.default(nil),
                output_chars: Joi.integer(gte: 1, lte: 1_000_000) |> Joi.default(64_000),
                tool_output_bytes: Joi.integer(gte: 256, lte: 1_000_000) |> Joi.default(32_768)
              },
              unrecognized_keys: :error
            )
            |> Joi.default(%{
              model_calls: 60,
              tool_calls: 200,
              retries: 1,
              elapsed_ms: nil,
              total_tokens: nil,
              total_cost: nil,
              output_chars: 64_000,
              tool_output_bytes: 32_768
            })
        },
        unrecognized_keys: :error
      ),
    output_schema: Joi.object(%{state: Joi.map(), response: Joi.map()})

  flow do
    step "start_request",
      action: StartRequest,
      params: %{
        flow: %{id: "stratta/loop/flow", vsn: 1},
        input: input(:input),
        instructions: input(:instructions),
        model: input(:model),
        fallback_models: input(:fallback_models),
        options: input(:options),
        prompt_cache: input(:prompt_cache),
        stream: input(:stream),
        context_window: input(:context),
        max_model_calls: input([:limits, :model_calls]),
        max_tool_rounds: input([:limits, :model_calls]),
        max_tool_calls: input([:limits, :tool_calls]),
        max_retries: input([:limits, :retries]),
        max_elapsed_ms: input([:limits, :elapsed_ms]),
        max_total_tokens: input([:limits, :total_tokens]),
        max_total_cost: input([:limits, :total_cost]),
        max_output_chars: input([:limits, :output_chars]),
        max_tool_output_bytes: input([:limits, :tool_output_bytes])
      }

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

    output result("finalize")
  end
end
