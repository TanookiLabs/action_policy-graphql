# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)

desc "Run specs on the Execution::Next engine (graphql-ruby >= 2.6)"
task "spec:next" do
  sh({"GRAPHQL_EXECUTION" => "next"}, "bundle exec rspec")
end

desc "Run specs on both execution engines"
task spec_all: ["spec", "spec:next"]

begin
  require "rubocop/rake_task"
  RuboCop::RakeTask.new

  RuboCop::RakeTask.new("rubocop:md") do |task|
    task.options << %w[-c .rubocop-md.yml]
  end
rescue LoadError
  task(:rubocop) {}
  task("rubocop:md") {}
end

task default: %w[rubocop rubocop:md spec]
