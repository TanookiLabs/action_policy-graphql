# frozen_string_literal: true

require "action_policy/graphql/types/authorization_result"

module ActionPolicy
  using RubyNext

  module GraphQL
    # Add DSL to add policy rules as fields
    #
    # Example:
    #
    #   class PostType < ::GraphQL::Schema::Object
    #     # Adds can_edit, can_destroy fields with
    #     # AuthorizationResult type.
    #
    #     expose_authorization_rules :edit?, :destroy?, prefix: "can_"
    #   end
    #
    # Prefix is "can_" by default.
    module Fields
      def self.included(base)
        base.extend ClassMethods
      end

      module ClassMethods
        def expose_authorization_rules(*rules, field_name: nil, prefix: ::ActionPolicy::GraphQL.default_authorization_field_prefix, field_options: {}, **options)
          raise ArgumentError, "Cannot specify field_name for multiple rules" if rules.size > 1 && !field_name.nil?

          rules.each do |rule|
            gql_field_name = field_name || "#{prefix}#{rule.to_s.delete("?")}"

            # Dual-path resolution: the legacy interpreter uses the instance
            # method below; Execution::Next (graphql-ruby >= 2.6) resolves
            # via the class-side `resolve_each:`, instantiating the type so
            # per-type overrides (current_user, memoization, namespaces)
            # apply on both engines. The method name is prefixed so a rule
            # can never define a class method that shadows a built-in
            # (e.g. `self.name`).
            next_kwargs = {}
            if ActionPolicy::GraphQL.next_execution_supported?
              each_method = :"__resolve_#{gql_field_name}"
              next_kwargs[:resolve_each] = each_method
              define_singleton_method(each_method) do |object, context, **|
                new(object, context).public_send(gql_field_name)
              end
            end

            field gql_field_name,
              ActionPolicy::GraphQL::Types::AuthorizationResult,
              null: false,
              **next_kwargs,
              **field_options

            define_method(gql_field_name) do
              allowance_to(rule, object, **options)
            end
          end
        end
      end
    end
  end
end
