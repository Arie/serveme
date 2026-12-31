# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

module TestRunner
  # Main runner that orchestrates task execution with dependency management
  class Runner
    extend T::Sig

    # Task definition with dependencies
    class TaskDefinition < T::Struct
      const :name, Symbol
      const :command, T.any(String, T.proc.returns(String))
      const :depends_on, T::Array[Symbol], default: []
      const :parent, T.nilable(Symbol), default: nil
      const :skip_if_parent_failed, T::Boolean, default: false
      const :run_after_parent, T::Boolean, default: false
      const :is_autocorrect, T::Boolean, default: false
    end

    sig { params(formatter: Formatters::Base, verbose: T::Boolean, manage_formatter: T::Boolean, fail_fast: T::Boolean).void }
    def initialize(formatter:, verbose: false, manage_formatter: true, fail_fast: false)
      @formatter = formatter
      @verbose = verbose
      @manage_formatter = manage_formatter
      @fail_fast = fail_fast
      @task_definitions = T.let({}, T::Hash[Symbol, TaskDefinition])
      @completed_tasks = T.let({}, T::Hash[Symbol, Task])
      @pre_completed_names = T.let({}, T::Hash[Symbol, T::Boolean])
      @mutex = T.let(Mutex.new, Mutex)
    end

    sig do
      params(
        name: Symbol,
        command: T.any(String, T.proc.returns(String)),
        depends_on: T::Array[Symbol],
        parent: T.nilable(Symbol),
        skip_if_parent_failed: T::Boolean,
        run_after_parent: T::Boolean,
        is_autocorrect: T::Boolean
      ).void
    end
    def define_task(name:, command:, depends_on: [], parent: nil, skip_if_parent_failed: false, run_after_parent: false, is_autocorrect: false)
      @task_definitions[name] = TaskDefinition.new(
        name: name,
        command: command,
        depends_on: depends_on,
        parent: parent,
        skip_if_parent_failed: skip_if_parent_failed,
        run_after_parent: run_after_parent,
        is_autocorrect: is_autocorrect
      )
    end

    # Mark a task as already completed from a previous section run.
    # Dependencies on this task will be satisfied without re-executing it.
    sig { params(name: Symbol).void }
    def pre_complete_task(name:)
      task = Task.new(name: name, command: "true", dependencies: [])
      fake_status = Object.new
      fake_status.define_singleton_method(:success?) { true }
      task.instance_variable_set(:@status, T.unsafe(fake_status))
      task.instance_variable_set(:@duration, 0.0)
      @completed_tasks[name] = task
      @pre_completed_names[name] = true
    end

    sig { returns(Result) }
    def run
      @formatter.start if @manage_formatter
      all_tasks = []
      all_threads = []
      start_time = Time.now
      threads_mutex = Mutex.new

      @task_definitions.each_value do |td|
        @formatter.register_task(name: td.name, dependencies: td.depends_on, is_autocorrect: td.is_autocorrect)
      end

      # Find tasks that can start immediately (no dependencies)
      independent_tasks = @task_definitions.values.select { |td| td.depends_on.empty? && !td.run_after_parent }

      # Run independent tasks in parallel
      threads = independent_tasks.map do |task_def|
        start_task_thread(task_def, all_tasks, all_threads, threads_mutex)
      end

      threads_mutex.synchronize { all_threads.concat(threads) }

      # Trigger dependents for pre-completed tasks (from previous sections)
      @pre_completed_names.each_key do |pre_name|
        pre_task = @completed_tasks[pre_name]
        trigger_dependent_tasks(pre_task, all_tasks, all_threads, threads_mutex) if pre_task
      end

      # Wait until all defined tasks have been completed
      loop do
        threads_ended = threads_mutex.synchronize { all_threads.none?(&:alive?) }
        remaining = @mutex.synchronize do
          @task_definitions.keys - @completed_tasks.keys
        end

        break if remaining.empty?
        if threads_ended
          record_lost_tasks(remaining)
          break
        end
        sleep 0.05
      end

      # Collect all completed tasks (excluding pre-completed ones from previous sections)
      @mutex.synchronize do
        all_tasks.concat(@completed_tasks.values.reject { |t| @pre_completed_names.key?(t.name) })
      end

      elapsed = (Time.now - start_time).round(3)
      total_duration = T.let(elapsed.to_f, Float)
      @formatter.stop if @manage_formatter

      Result.new(tasks: all_tasks, total_duration: total_duration)
    end

    private

    sig { params(task_def: TaskDefinition, all_tasks: T::Array[Task], all_threads: T::Array[Thread], threads_mutex: Mutex).returns(Thread) }
    def start_task_thread(task_def, all_tasks, all_threads, threads_mutex)
      Thread.new do
        task = begin
          execute_task(task_def)
        rescue StandardError => e
          crashed_task(task_def, e)
        end
        @mutex.synchronize { @completed_tasks[task.name] = task }
        trigger_dependent_tasks(task, all_tasks, all_threads, threads_mutex)
        task
      rescue StandardError => e
        warn "Starting the dependents of #{task_def.name} crashed in the test runner:\n#{e.full_message(highlight: false)}"
      end
    end

    sig { params(names: T::Array[Symbol]).void }
    def record_lost_tasks(names)
      @mutex.synchronize do
        names.each do |name|
          @completed_tasks[name] = build_skipped_task(T.must(@task_definitions[name]), "the test runner crashed")
        end
      end
    end

    sig { params(task_def: TaskDefinition, error: StandardError).returns(Task) }
    def crashed_task(task_def, error)
      warn "#{task_def.name} crashed in the test runner:\n#{error.full_message(highlight: false)}"
      task = build_task(task_def)
      task.mark_crashed(error: error)
      task
    end

    sig { params(task_def: TaskDefinition).returns(Task) }
    def execute_task(task_def)
      task = build_task(task_def)

      # Check if we should skip due to parent failure
      parent = task_def.parent
      if task_def.skip_if_parent_failed && parent
        parent_task = @completed_tasks[parent]
        if parent_task && parent_task.failed?
          task.mark_skipped(reason: "Skipped due to #{parent} failure")
          @formatter.complete_task(task)
          return task
        end
      end

      @formatter.start_task(task)

      task.run(verbose: @verbose)

      @formatter.complete_task(task)
      task
    end

    sig { params(task: Task, all_tasks: T::Array[Task], all_threads: T::Array[Thread], threads_mutex: Mutex).void }
    def trigger_dependent_tasks(task, all_tasks, all_threads, threads_mutex)
      # Find tasks that depend on this task or should run after it
      dependent_tasks = @task_definitions.values.select do |td|
        (td.depends_on.include?(task.name) || (td.run_after_parent && td.parent == task.name)) &&
          !@completed_tasks.key?(td.name)
      end

      dependent_tasks.each do |task_def|
        next if task_def.depends_on.any? { |dep| !@completed_tasks.key?(dep) }

        # A dependency that failed or was skipped leaves a half-prepared
        # world (rspec against a stale DB), so skip and cascade.
        blocking_dep = task_def.depends_on.find { |dep| !@completed_tasks[dep]&.success? }
        skip_reason = if blocking_dep
          "#{blocking_dep.to_s.tr('_', ' ')} did not pass"
        elsif @fail_fast && @completed_tasks.values.any?(&:failed?)
          "fail-fast"
        end

        if skip_reason
          skipped_task = build_skipped_task(task_def, skip_reason)
          @formatter.complete_task(skipped_task)
          @mutex.synchronize { @completed_tasks[skipped_task.name] = skipped_task }
          trigger_dependent_tasks(skipped_task, all_tasks, all_threads, threads_mutex)
          next
        end

        thread = start_task_thread(task_def, all_tasks, all_threads, threads_mutex)
        threads_mutex.synchronize { all_threads << thread }
      end
    end

    sig { params(task_def: TaskDefinition, reason: String).returns(Task) }
    def build_skipped_task(task_def, reason)
      task = build_task(task_def)
      task.mark_skipped(reason: reason)
      task
    end

    sig { params(task_def: TaskDefinition).returns(Task) }
    def build_task(task_def)
      Task.new(
        name: task_def.name,
        command: task_def.command,
        parent: task_def.parent,
        dependencies: task_def.depends_on,
        is_autocorrect: task_def.is_autocorrect
      )
    end
  end
end
