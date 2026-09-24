defmodule DataGeneratorTest do
  use ExUnit.Case

  describe "generate/1" do
    test "generates the requested number of request payloads" do
      requests = DataGenerator.generate(3)

      assert length(requests) == 3

      assert Enum.map(requests, & &1.key) == [
               "request-1",
               "request-2",
               "request-3"
             ]

      assert Enum.all?(
               requests,
               &is_map(&1.payload)
             )
    end

    test "returns an empty list for zero requests" do
      assert DataGenerator.generate(0) == []
    end
  end
end
