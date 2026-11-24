# タスク管理: クラスとオブジェクト、ブロック、保存して後で呼ぶ Proc、例外の使用例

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

  # 完了にする（TodoList#complete から呼ぶ）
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

  # タスクを足して返す。空のタイトルは ArgumentError
  #: (String) -> TodoItem
  def add(title)
    raise ArgumentError, "title must not be empty" if title.empty?
    task = TodoItem.new(@next_id, title)
    @next_id += 1
    @tasks << task
    notify("added", task)
    task
  end

  # id のタスクを完了にして返す。無ければ KeyError
  #: (Integer) -> TodoItem
  def complete(id)
    task = @tasks.find { |t| t.id == id }
    raise KeyError, "no task #{id}" if task.nil?
    task.complete
    notify("completed", task)
    task
  end

  # 未完了のタスクを順にブロックに渡し、その数を返す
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

  # 変更を知らせる Proc を登録する（保存しておき、add と complete のたびに呼ぶ）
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
