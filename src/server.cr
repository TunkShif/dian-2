require "./project"
require "./bootstrap"

Marten.setup
Marten.apply_execution_context_parallelism
Marten::Server.setup

Dian::Bootstrap.start

Process.on_terminate do
  Marten::Log.info { "Shutting down" }
  Dian::Bootstrap.stop
  Marten::Server.stop
end

Marten::Log.info { "Marten running on #{Marten::Server.addresses.join(", ")} (Press CTRL+C to quit)" }
Marten::Server.start
