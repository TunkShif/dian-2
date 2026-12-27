ENV["MARTEN_ENV"] = "test"

require "spec"

require "../src/project"
require "marten/spec"
require "./support/**"

Spec.before_suite do
  Archive::FtsIndex.ensure!
end
