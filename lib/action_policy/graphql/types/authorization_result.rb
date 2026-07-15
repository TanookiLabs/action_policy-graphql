# frozen_string_literal: true

require "action_policy/graphql/types/failure_reasons"

module ActionPolicy
  module GraphQL
    module Types
      class AuthorizationResult < ::GraphQL::Schema::Object
        # Under Execution::Next a plain field direct-sends to the result
        # object, skipping the `value == true` guards below — declare
        # class-side resolvers when the engine is available. The instance
        # methods stay for the legacy interpreter.
        next_supported = ActionPolicy::GraphQL.next_execution_supported?

        field :value, Boolean, null: false, description: "Result of applying a policy rule"
        field :message, String, null: true, description: "Human-readable error message",
          **(next_supported ? {resolve_each: :__resolve_message} : {})
        field :reasons, FailureReasons, null: true, description: "Reasons of check failure",
          **(next_supported ? {resolve_each: :__resolve_reasons} : {})

        def self.__resolve_message(result, _context, **)
          result.message unless result.value == true
        end

        def self.__resolve_reasons(result, _context, **)
          result.reasons unless result.value == true
        end

        def message
          self.class.__resolve_message(object, context)
        end

        def reasons
          self.class.__resolve_reasons(object, context)
        end
      end
    end
  end
end
