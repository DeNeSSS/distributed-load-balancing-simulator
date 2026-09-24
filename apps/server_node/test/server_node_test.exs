defmodule ServerNodeTest do
  use ExUnit.Case
  doctest ServerNode

  test "ping" do
    assert ServerNode.ping() == :pang
  end

  describe "submit/2" do
    test "executes the default task locally" do
      assert ServerNode.submit(%{value: 42},
               node: node()
             ) == {:ok, %{value: 42}}
    end

    test "accepts a node atom as a direct-target shorthand" do
      assert ServerNode.submit(:hello, node()) ==
               {:ok, :hello}
    end

    test "routes the same key deterministically" do
      nodes = [node(), :worker@host]

      assert ServerNode.LoadBalancer.ConsistentHash.select_node(
               nodes,
               "session-1"
             ) ==
               ServerNode.LoadBalancer.ConsistentHash.select_node(
                 nodes,
                 "session-1"
               )
    end

    test "rejects an invalid task module" do
      assert {:error, {:invalid_task, InvalidTask}} =
               ServerNode.submit(:payload,
                 task: InvalidTask
               )
    end

    test "returns an error for invalid options without stopping the server" do
      assert {:error, {:invalid_options, [:invalid_option]}} =
               ServerNode.submit(:payload, [
                 :invalid_option
               ])

      assert Process.alive?(Process.whereis(ServerNode))
    end
  end

  describe "cluster" do
    test "returns the connected peer list" do
      assert is_list(ServerNode.peers())
    end
  end
end
