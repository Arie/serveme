# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

module TestRunner
  module Formatters
    # Fancy formatter with animated progress display
    class Fancy < Base
      extend T::Sig

      FRAMES = [ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" ]
      OK = "\e[92m✓\e[0m"
      CROSS = "\e[91m✗\e[0m"
      DISPLAY_THREAD_JOIN_TIMEOUT = 0.15
      DISPLAY_UPDATE_INTERVAL = 0.1

      sig { params(verbose: T::Boolean).void }
      def initialize(verbose: false)
        @verbose = verbose
        @sections = T.let([], T::Array[T::Hash[Symbol, T.untyped]])
        @tasks = T.let({}, T::Hash[Symbol, T::Hash[Symbol, T.untyped]])
        @mutex = T.let(Mutex.new, Mutex)
        @display_thread = T.let(nil, T.nilable(Thread))
        @running = T.let(false, T::Boolean)
        @last_display_lines = T.let(0, Integer)
      end

      sig { override.void }
      def start
        puts unless @verbose
      end

      sig { override.void }
      def stop
        return if @verbose

        @mutex.synchronize { @running = false }
        if @display_thread
          @display_thread.join(DISPLAY_THREAD_JOIN_TIMEOUT)
          @display_thread.kill if @display_thread.alive?
          @display_thread = nil
        end
        print "\r\e[K"
      end

      sig { override.params(section_name: String).void }
      def start_section(section_name)
        @mutex.synchronize do
          @sections << {
            name: section_name,
            status: :running,
            tasks: [],
            start_time: Time.now,
            duration: nil
          }
        end
      end

      sig { override.params(section_name: String).void }
      def complete_section(section_name)
        @mutex.synchronize do
          section = @sections.find { |s| s[:name] == section_name }
          if section
            # Determine section status based on task results
            section_task_names = section[:tasks]
            not_success = %i[failed skipped].freeze
            has_failures = section_task_names.any? { |task_name| not_success.include?(@tasks[task_name]&.[](:status)) }
            section[:status] = has_failures ? :failed : :success
            section[:duration] = (Time.now - section[:start_time]).round(3)
          end
        end
      end

      sig { override.params(name: Symbol, dependencies: T::Array[Symbol], is_autocorrect: T::Boolean).void }
      def register_task(name:, dependencies:, is_autocorrect:)
        return if @verbose

        @mutex.synchronize do
          @tasks[name] ||= new_task_entry(name, dependencies, is_autocorrect)
          add_to_current_section(name)
          start_display if !@running
        end
      end

      sig { override.params(task: Task).void }
      def start_task(task)
        return if @verbose

        @mutex.synchronize do
          entry = (@tasks[task.name] ||= new_task_entry(task.name, task.dependencies, task.is_autocorrect))
          entry[:status] = :running
          entry[:start_time] = Time.now

          add_to_current_section(task.name)
          start_display if !@running
        end
      end

      sig { override.params(task: Task).void }
      def complete_task(task)
        return if @verbose

        @mutex.synchronize do
          task_data = @tasks[task.name]
          if task_data
            task_data[:status] = if task.skipped
              :skipped
            elsif task.success?
              :success
            else
              :failed
            end
            task_data[:duration] = task.duration
            task_data[:end_time] = Time.now
            task_data[:skip_reason] = task.skip_reason
          end
        end
      end

      sig { override.params(failed_tasks: T::Array[Task], verbose: T::Boolean).void }
      def print_failures(failed_tasks, verbose: false)
        return if verbose || failed_tasks.empty?

        puts
        puts "=" * 80
        puts "FAILED TASKS"
        puts "=" * 80

        failed_tasks.each_with_index do |task, index|
          puts if index > 0 # Blank line between failures

          puts
          puts "─" * 80
          name = task.name.to_s.tr("_", " ").upcase
          name += " (AUTOCORRECT)" if task.is_autocorrect
          puts "✗ #{name}"
          puts "  Duration: #{task.duration}s"
          puts "─" * 80
          puts
          puts task.output
        end

        puts
        puts "=" * 80
        puts
      end

      sig { override.params(section_results: T::Hash[String, Result], total_duration: Float, all_passed: T::Boolean).void }
      def print_final_summary(section_results, total_duration:, all_passed:)
        puts

        if section_results.length > 1
          puts "━" * 80
          section_results.each do |section_name, result|
            status_icon = result.failed? ? CROSS : OK
            puts "#{status_icon} Section: #{section_name} - #{result.tasks.length} tasks in #{result.total_duration}s"
          end
          puts "━" * 80
        end

        total_tasks = section_results.values.sum { |r| r.tasks.length }
        if all_passed
          puts "#{OK} All #{total_tasks} tasks passed in #{total_duration} seconds"
        else
          failed_tasks = section_results.values.flat_map(&:failed_tasks)
          skipped_tasks = section_results.values.flat_map(&:skipped_tasks)
          failed_count = failed_tasks.length
          skipped_count = skipped_tasks.length
          puts "#{CROSS} #{failed_count} of #{total_tasks} tasks failed in #{total_duration} seconds"
          puts
          puts "Failed tasks:"
          failed_tasks.each do |task|
            name = task.name.to_s.tr("_", " ")
            name += " (autocorrect)" if task.is_autocorrect
            puts "  #{CROSS} #{name}"
          end
          if skipped_count > 0
            puts
            puts "Skipped tasks:"
            skipped_tasks.each do |task|
              name = task.name.to_s.tr("_", " ")
              name += " (autocorrect)" if task.is_autocorrect
              puts "  \e[93m⊘\e[0m #{name}"
            end
          end
        end

        print_slowest_tasks(section_results)
        puts
      end

      sig { params(section_results: T::Hash[String, Result]).void }
      def print_slowest_tasks(section_results)
        ran = section_results.values.flat_map(&:tasks).reject(&:skipped)
        return if ran.length < 2

        puts
        puts "Slowest tasks:"
        ran.sort_by { |task| -task.duration }.first(5).each do |task|
          name = task.name.to_s.tr("_", " ")
          name += " (autocorrect)" if task.is_autocorrect
          puts "  #{name} — #{task.duration}s"
        end
      end

      sig { override.params(result: Result, verbose: T::Boolean).void }
      def print_summary(result, verbose: false)
        # Summary is printed by print_final_summary
      end

      private

      sig { void }
      def start_display
        return if @running

        @running = true
        @display_thread = Thread.new do
          frame_index = 0

          loop do
            @mutex.synchronize do
              if @last_display_lines > 0 && frame_index > 0
                print "\e[#{@last_display_lines}A\e[J"
              end

              lines_displayed = display_dependency_tree(frame_index)
              @last_display_lines = lines_displayed
            end

            # T.unsafe needed because Sorbet doesn't understand @running can change from another thread
            break if !T.unsafe(@running)
            frame_index += 1
            sleep DISPLAY_UPDATE_INTERVAL
          end
        end
      end

      sig { params(frame_index: Integer).returns(Integer) }
      def display_dependency_tree(frame_index)
        lines = 0

        # A flat list: the task graph is a DAG, so a tree would repeat shared nodes.
        show_headers = @sections.length > 1

        @sections.each do |section|
          indent = ""

          if show_headers
            lines += display_section_header(section, frame_index)
            indent = "  "
          end

          lines += display_task_list(section[:tasks], frame_index, indent)
        end

        lines
      end

      sig { params(section: T::Hash[Symbol, T.untyped], frame_index: Integer).returns(Integer) }
      def display_section_header(section, frame_index)
        case section[:status]
        when :running
          elapsed = (Time.now - section[:start_time]).round(1)
          spinner = "\e[96m#{FRAMES[frame_index % FRAMES.size]}\e[0m"
          puts "#{spinner} Section: #{section[:name]} (#{elapsed}s)"
        when :success
          puts "#{OK} Section: #{section[:name]} (#{section[:duration]}s)"
        when :failed
          puts "#{CROSS} Section: #{section[:name]} (#{section[:duration]}s)"
        end
        1
      end

      sig { params(task_names: T::Array[Symbol], frame_index: Integer, indent: String).returns(Integer) }
      def display_task_list(task_names, frame_index, indent)
        finished = %i[success failed skipped].freeze
        finished_names = task_names.select { |name| finished.include?(@tasks[name]&.[](:status)) }.to_set

        # Topological order, so every task keeps its row for the whole run.
        depth_cache = T.let({}, T::Hash[Symbol, Integer])
        ordered = task_names.each_with_index
                            .sort_by { |name, index| [ task_depth(name, depth_cache), index ] }
                            .map(&:first)

        lines = 0
        ordered.each do |name|
          task_data = @tasks[name]
          next unless task_data

          line = format_task_line(task_data, frame_index, finished_names)
          next if line.nil?

          puts "#{indent}#{line}"
          lines += 1
        end
        lines
      end

      # Longest dependency chain ending at this task.
      sig { params(name: Symbol, cache: T::Hash[Symbol, Integer]).returns(Integer) }
      def task_depth(name, cache)
        cached = cache[name]
        return cached if cached

        deps = @tasks[name]&.[](:dependencies) || []
        cache[name] = 0
        cache[name] = deps.empty? ? 0 : 1 + (deps.map { |dep| task_depth(dep, cache) }.max || 0)
      end

      sig { params(task_data: T::Hash[Symbol, T.untyped], frame_index: Integer, finished_names: T::Set[Symbol]).returns(T.nilable(String)) }
      def format_task_line(task_data, frame_index, finished_names)
        name = task_data[:display_name]

        case task_data[:status]
        when :running
          elapsed = Time.now - task_data[:start_time]
          spinner = "\e[96m#{FRAMES[frame_index % FRAMES.size]}\e[0m"
          "#{spinner} #{name} (#{elapsed.round(1)}s)"
        when :pending
          blocked = task_data[:dependencies].any? { |dep| !finished_names.include?(dep) }
          suffix = blocked ? " (waiting)" : ""
          "\e[90m○ #{name}#{suffix}\e[0m"
        when :success
          "#{OK} #{name} passed in #{task_data[:duration]} seconds"
        when :failed
          "#{CROSS} #{name} failed in #{task_data[:duration]} seconds"
        when :skipped
          skip = "\e[93m⊘\e[0m"
          "#{skip} #{name} skipped: #{task_data[:skip_reason]}"
        end
      end

      sig { params(name: Symbol, dependencies: T::Array[Symbol], is_autocorrect: T::Boolean).returns(T::Hash[Symbol, T.untyped]) }
      def new_task_entry(name, dependencies, is_autocorrect)
        display_name = name.to_s.tr("_", " ")
        display_name += " (autocorrect)" if is_autocorrect
        {
          display_name: display_name,
          status: :pending,
          start_time: nil,
          duration: nil,
          dependencies: dependencies
        }
      end

      sig { params(name: Symbol).void }
      def add_to_current_section(name)
        current_section = @sections.last
        return unless current_section

        current_section[:tasks] << name unless current_section[:tasks].include?(name)
      end
    end
  end
end
