# frozen_string_literal: true

shared_context "common:graphql" do
  let(:context) { {} }
  let(:variables) { {} }
  let(:field) { result.fetch("data").keys.first }
  let(:schema) { raise NotImplementedError.new("Specify schema under test, e.g. `let(:schema) { MySchema }`") }

  let(:data) do
    raise "API Query failed:\n\tquery: #{query}\n\terrors: #{result["errors"]}" if result.key?("errors")
    result.fetch("data").dig(*field.split("->"))
  end

  let(:errors) { result["errors"]&.map { |err| err["message"] } }

  # for connection responses
  let(:edges) { data.fetch("edges").map { |node| node.fetch("node") } }
  let(:page_info) { data.fetch("pageInfo") }

  # GRAPHQL_EXECUTION=next runs every query through the breadth-first
  # Execution::Next engine (graphql-ruby >= 2.6); otherwise the legacy
  # interpreter runs. CI exercises both.
  subject(:result) do
    if ENV["GRAPHQL_EXECUTION"] == "next"
      unless ActionPolicy::GraphQL.next_execution_supported?
        raise "GRAPHQL_EXECUTION=next requires graphql-ruby >= 2.6 (got #{::GraphQL::VERSION})"
      end

      schema.execute_next(
        query,
        context: context,
        variables: variables
      )
    else
      schema.execute(
        query,
        context: context,
        variables: variables
      )
    end
  end
end
