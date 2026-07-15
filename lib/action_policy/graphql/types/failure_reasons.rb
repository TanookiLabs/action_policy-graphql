# frozen_string_literal: true

module ActionPolicy
  module GraphQL
    module Types
      class FailureReasons < ::GraphQL::Schema::Object
        field :details, String, null: false, description: "JSON-encoded map of reasons",
          **(ActionPolicy::GraphQL.next_execution_supported? ? {resolve_each: :__resolve_details} : {})
        field :full_messages, [String], null: false, description: "Human-readable errors"

        def self.__resolve_details(reasons, _context, **)
          reasons.details.to_json
        end

        def details
          self.class.__resolve_details(object, context)
        end
      end
    end
  end
end
