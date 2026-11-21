defmodule ServerNode.Task.TimerTest do
  use ExUnit.Case, async: true

  test "accepts fractional seconds" do
    assert ServerNode.Task.Timer.execute(0.001) == :ok
  end

  test "accepts whole seconds" do
    assert ServerNode.Task.Timer.execute(0) == :ok
  end
end
