require "./command"

module Bot
  class Router
    getter commands : Array(Command)

    def initialize(commands : Array(Command) = [] of Command)
      @commands = [] of Command
      @lookup = {} of String => Command
      commands.each { |cmd| register(cmd) }
    end

    def register(command : Command) : self
      @commands << command
      @lookup[command.name] = command
      command.aliases.each do |alias_name|
        @lookup[alias_name] = command
      end
      self
    end

    def lookup(name : String) : Command?
      @lookup[name]?
    end
  end
end
