defmodule ServerNodeTest do
  use ExUnit.Case
  doctest ServerNode

  test "greets the world" do
    assert ServerNode.hello() == :world
  end
end
