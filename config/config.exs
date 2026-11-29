import Config

config :logger, :default_handler, config: [type: :standard_error]
config :logger, level: :warning

config :req_llm, load_dotenv: false
