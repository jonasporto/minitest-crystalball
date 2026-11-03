# frozen_string_literal: true

module Minitest
  module Crystalball
    module Strategies
      # Rails instrumentation, when ActiveSupport::Notifications is loaded:
      #
      # - templates, partials and layouts, on every render (patching template
      #   compilation would see only the first render, because compiled
      #   templates are cached for the rest of the process);
      # - tables named in SQL, which links fixtures and schema changes to the
      #   tests that query them. Fixture loading and schema queries are skipped:
      #   they happen once per process, not because of one test;
      # - the mark "rails:routes" on every test that processed a request or
      #   generated a URL. Routes are drawn once per process, inside whichever
      #   test came first, so coverage alone links a routes file to that one
      #   test; map the routes file to this mark instead (marks in the
      #   predictor configuration).
      class Notifications
        RENDER_EVENTS = /\Arender_(template|partial|collection|layout)\.action_view\z/
        SKIPPED_SQL = %w[SCHEMA TRANSACTION].freeze
        TABLE = /\b(?:FROM|JOIN|INTO|UPDATE)\s+((?:["`]?\w+["`]?\.)?["`]?\w+["`]?)/i

        def self.tables_in(sql)
          sql.to_s.scan(TABLE).map { |(name)| name.split(".").last.delete(%("`)) }.uniq
        end

        ROUTES_MARK = "rails:routes"

        module RouteSetHook
          def call(env)
            Minitest::Crystalball.mark(Notifications::ROUTES_MARK)
            super
          end

          def url_for(*args, **kwargs, &block)
            Minitest::Crystalball.mark(Notifications::ROUTES_MARK)
            super
          end
        end

        # Named route helpers (page_path, page_url) skip RouteSet#url_for.
        module UrlHelperHook
          def call(*args, **kwargs, &block)
            Minitest::Crystalball.mark(Notifications::ROUTES_MARK)
            super
          end
        end

        def initialize(recorder)
          @recorder = recorder
        end

        def install!
          return unless defined?(::ActiveSupport::Notifications)

          if defined?(::ActionDispatch::Routing::RouteSet) &&
             !::ActionDispatch::Routing::RouteSet.ancestors.include?(RouteSetHook)
            ::ActionDispatch::Routing::RouteSet.prepend(RouteSetHook)
            helpers = ::ActionDispatch::Routing::RouteSet::NamedRouteCollection
            %w[UrlHelper UrlHelper::OptimizedUrlHelper].each do |name|
              klass = name.split("::").reduce(helpers) { |mod, part| mod.const_defined?(part, false) ? mod.const_get(part, false) : nil }
              klass&.prepend(UrlHelperHook) unless klass.nil? || klass.ancestors.include?(UrlHelperHook)
            end
          end

          recorder = @recorder
          ::ActiveSupport::Notifications.subscribe(RENDER_EVENTS) do |*, payload|
            recorder.add(:templates, recorder.paths.relative(payload[:identifier])) if recorder.recording_test?
          end
          ::ActiveSupport::Notifications.subscribe("start_processing.action_controller") do |*|
            recorder.mark(ROUTES_MARK) if recorder.recording_test?
          end
          ::ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
            next unless recorder.recording_test?
            next if payload[:cached] || SKIPPED_SQL.include?(payload[:name]) || payload[:name].to_s.match?(/fixture/i)

            self.class.tables_in(payload[:sql]).each { |table| recorder.add(:tables, table) }
          end
        end

        def before(_record); end

        def after(_record); end
      end
    end
  end
end
