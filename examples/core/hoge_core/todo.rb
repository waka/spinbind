# Todo list: example of classes and objects, blocks, stored Procs and exceptions

class TodoItem
  #: (Integer, String) -> void
  def initialize(id, title)
    @id = id
    @title = title
    @done = false
  end

  #: () -> Integer
  def id = @id

  #: () -> String
  def title = @title

  #: () -> bool
  def done? = @done

  # Marks it done (called from TodoList#complete)
  #: () -> void
  def complete
    @done = true
    nil
  end
end

class TodoList
  #: (String) -> void
  def initialize(name)
    @name = name
    @tasks = []
    @next_id = 1
    @handlers = []
  end

  #: () -> String
  def name = @name

  # Adds a todo and returns it. An empty title raises ArgumentError
  #: (String) -> TodoItem
  def add(title)
    raise ArgumentError, "title must not be empty" if title.empty?
    task = TodoItem.new(@next_id, title)
    @next_id += 1
    @tasks << task
    notify("added", task)
    task
  end

  # Completes the todo with this id and returns it. KeyError if missing
  #: (Integer) -> TodoItem
  def complete(id)
    task = @tasks.find { |t| t.id == id }
    raise KeyError, "no task #{id}" if task.nil?
    task.complete
    notify("completed", task)
    task
  end

  # Yields each open todo in order and returns their count
  #: () { (TodoItem) -> void } -> Integer
  def each_pending
    n = 0
    @tasks.each do |t|
      next if t.done?
      yield t
      n += 1
    end
    n
  end

  # Registers a change listener (stored and called on every add and complete)
  #: (^(String, TodoItem) -> void) -> void
  def on_change(handler)
    @handlers << handler
    nil
  end

  #: () -> Array[TodoItem]
  def tasks = @tasks

  private

  def notify(event, task)
    @handlers.each { |h| h.call(event, task) }
  end
end
