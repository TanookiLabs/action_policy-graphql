# frozen_string_literal: true

module ActionPolicy
  module GraphQL
    # Add `authorized` option to the field
    #
    # Example:
    #
    #   class PostType < ::GraphQL::Schema::Object
    #     field :comments, null: false, authorized: true
    #
    #     # or with options
    #     field :comments, null: false, authorized: { type: :relation, with: MyPostPolicy }
    #   end
    #
    # Extensions are bimodal: the legacy interpreter calls them per object
    # with `object:`/`value:` (where `object` is the type instance), while
    # Execution::Next (graphql-ruby >= 2.6) calls them once per batch with
    # `objects:`/`values:` arrays of raw underlying objects. Each hook
    # dispatches on which keyword arrived.
    module AuthorizedField
      class Extension < ::GraphQL::Schema::FieldExtension
        def initialize(field:, options:)
          super(field: field, options: options&.dup || {})
        end

        def extract_option(key, &default)
          value = options.fetch(key, &default)
          options.delete key
          value
        end

        private

        # Execution::Next passes raw objects to extensions (no type
        # instances exist); wrap one so ActionPolicy behaviour helpers
        # (current_user, memoization, namespaces) work exactly as they do
        # on the legacy engine. `new` is protected on Schema::Object, hence
        # the send; `authorized_new` would re-run authorized? hooks.
        def type_instance(object, context)
          field.owner.send(:new, object, context)
        end

        # Route a rescued Unauthorized through the host schema's
        # `rescue_from` chain: with a handler the element resolves to the
        # handler's outcome (usually a field error); without one it
        # re-raises, matching the legacy engine's bubbling behavior (at
        # batch granularity under Execution::Next).
        def handle_unauthorized(error, context)
          context.query.handle_or_reraise(error)
        rescue ::GraphQL::ExecutionError => exec_err
          exec_err
        end
      end

      class AuthorizeExtension < Extension
        DEPRECATION_MESSAGE = "`authorize: *` for mutation fields is deprecated.  Please use `preauthorize: *` instead."

        class << self
          def show_authorize_mutation_deprecation
            return if defined?(@authorize_mutation_deprecation_shown)

            if defined?(ActiveSupport::Deprecation)
              ActiveSupport::Deprecation.warn(DEPRECATION_MESSAGE)
            else
              warn(DEPRECATION_MESSAGE)
            end

            @authorize_mutation_deprecation_shown = true
          end
        end

        def apply
          self.class.show_authorize_mutation_deprecation if field.mutation && field.mutation < ::GraphQL::Schema::Mutation

          @to = extract_option(:to) { ::ActionPolicy::GraphQL.default_authorize_rule }
          @raise = extract_option(:raise) { ::ActionPolicy::GraphQL.authorize_raise_exception }
        end

        def after_resolve(context:, object: nil, value: nil, objects: nil, values: nil, **_rest)
          unless values
            return value if value.nil?

            return authorize_value(value, object, context)
          end

          values.each_with_index.map do |val, i|
            next val if val.nil?

            authorize_value(val, type_instance(objects[i], context), context)
          end
        end

        private

        def authorize_value(val, behaviour, context)
          if @raise
            begin
              behaviour.authorize! val, to: @to, **options
              val
            rescue ::ActionPolicy::Unauthorized => err
              handle_unauthorized(err, context)
            end
          else
            behaviour.allowed_to?(@to, val, **options) ? val : nil
          end
        end
      end

      class PreauthorizeExtension < Extension
        def apply
          if options[:with].nil?
            raise ArgumentError, "You must specify the policy for preauthorization: " \
                                 "`field :#{field.name}, preauthorize: {with: SomePolicy}`"
          end

          @to = extract_option(:to) do
            if field.type.list?
              ::ActionPolicy::GraphQL.default_preauthorize_list_rule
            else
              ::ActionPolicy::GraphQL.default_preauthorize_node_rule
            end
          end

          @raise = extract_option(:raise) do
            if field.mutation
              ::ActionPolicy::GraphQL.preauthorize_mutation_raise_exception
            else
              ::ActionPolicy::GraphQL.preauthorize_raise_exception
            end
          end
        end

        def resolve(context:, arguments:, object: nil, objects: nil, **_rest)
          if objects
            # The rule is viewer-level (it authorizes the field name, not a
            # record), so one check covers the whole batch.
            instance = type_instance(objects.first, context)
            if @raise
              begin
                instance.authorize! field.name, to: @to, **options
              rescue ::ActionPolicy::Unauthorized => err
                return Array.new(objects.size, handle_unauthorized(err, context))
              end
              yield objects, arguments, nil
            elsif instance.allowed_to?(@to, field.name, **options)
              yield objects, arguments, nil
            else
              # Not yielding skips resolution; the extension's return value
              # becomes the batch result.
              Array.new(objects.size)
            end
          elsif @raise
            object.authorize! field.name, to: @to, **options
            yield object, arguments
          elsif object.allowed_to?(@to, field.name, **options)
            yield object, arguments
          end
        end
      end

      class AuthorizeFieldExtension < Extension
        def apply
          @to = extract_option(:to) { underscored_field_name }
          @raise = extract_option(:raise) { ::ActionPolicy::GraphQL.authorize_raise_exception }
        end

        def resolve(context:, arguments:, object: nil, objects: nil, **_rest)
          if objects
            # Authorize before resolution (as the legacy engine does), but
            # keep per-element isolation: failures ride the extension memo
            # and replace their element's value in after_resolve. Skipping
            # individual objects is not expressible in Next's extension
            # API, so unauthorized elements still resolve and are then
            # discarded.
            failures = {}
            objects.each_with_index do |obj, i|
              instance = type_instance(obj, context)
              if @raise
                begin
                  instance.authorize! obj, to: @to, **options
                rescue ::ActionPolicy::Unauthorized => err
                  failures[i] = handle_unauthorized(err, context)
                end
              elsif !instance.allowed_to?(@to, obj, **options)
                failures[i] = nil
              end
            end
            yield objects, arguments, failures
          elsif @raise
            object.authorize! object.object, to: @to, **options
            yield object, arguments
          elsif object.allowed_to?(@to, object.object, **options)
            yield object, arguments
          end
        end

        def after_resolve(value: nil, values: nil, memo: nil, **_rest)
          return value unless values
          return values unless memo.is_a?(Hash) && !memo.empty?

          values.each_with_index.map do |val, i|
            memo.key?(i) ? memo[i] : val
          end
        end

        private

        def underscored_field_name
          :"#{field.instance_variable_get(:@underscored_name)}?"
        end
      end

      class ScopeExtension < Extension
        def resolve(context:, arguments:, object: nil, objects: nil, **_rest)
          if objects
            # Under Execution::Next the yield returns the batch's resolved
            # values, so scoping happens here — before finish_extensions
            # runs ConnectionExtension and wraps arrays into connections
            # (mirroring the legacy order).
            values = yield(objects, arguments, nil)
            values.each_with_index.map do |val, i|
              next val if val.nil?

              type_instance(objects[i], context).authorized_scope(val, **options)
            end
          else
            value = yield(object, arguments)
            return value if value.nil?

            object.authorized_scope(value, **options)
          end
        end
      end

      def initialize(*args, preauthorize: nil, authorize: nil, authorized_scope: nil, authorize_field: nil, **kwargs, &block)
        if authorize && authorized_scope
          raise ArgumentError, "Only one of `authorize` and `authorized_scope` " \
                               "options could be specified. You can use `preauthorize` or `authorize_field` along with scoping"
        end

        if (!!authorize == !!preauthorize) ? authorize : authorize_field
          raise ArgumentError, "Only one of `authorize`, `preauthorize` or `authorize_field` " \
                               "options could be specified."
        end

        extensions = (kwargs[:extensions] ||= [])

        add_extension! extensions, AuthorizeExtension, authorize
        add_extension! extensions, ScopeExtension, authorized_scope
        add_extension! extensions, PreauthorizeExtension, preauthorize
        add_extension! extensions, AuthorizeFieldExtension, authorize_field

        super(*args, **kwargs, &block)
      end

      private

      def add_extension!(extensions, extension_class, options)
        return unless options

        options = {} if options == true

        extension = {extension_class => options}

        if extensions.is_a?(Hash)
          extensions.merge!(extension)
        else
          extensions << extension
        end
      end
    end
  end
end
