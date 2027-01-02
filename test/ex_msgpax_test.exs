defmodule ExMsgpaxTest do
  use ExUnit.Case
  require ExMsgpax.Types

  alias ExMsgpax.Types

  import ExMsgpax
  doctest ExMsgpax

  test "pack/unpack" do
    data = {1, 2, 3, {"foo", "bar"}, [true, false], %{"key" => "val"}, :atom, nil}
    assert data == pack!(data) |> unpack!
    data = ~N[2020-02-09 12:34:56]
    assert data == pack!(data) |> unpack!
    data = ~D[2020-02-09]
    assert data == pack!(data) |> unpack!
    data = ~T[12:34:56]
    assert data == pack!(data) |> unpack!
    data = URI.parse("https://eight-birds.com")
    assert data == pack!(data) |> unpack!
    data = %ExMsgpax.Struct{name: "test", data: %{"key"=> "val"}}
    assert data == pack!(data) |> unpack!
    data = %ExMsgpax.Struct{name: Foo, data: %{"key"=> "val", "atom" => :atom}}
    assert data == pack!(data) |> unpack!
    data = %RuntimeError{}
    assert data == pack!(data) |> unpack!
    data = Msgpax.Ext.new(99, "***OPAQUE DATA***")
    assert data == pack!(data) |> unpack!
  end

  test "pack/unpack compound struct" do
    data = [%RuntimeError{message: "error1"}]
    assert data == pack!(data) |> unpack!
    data = {%URI{}}
    assert data == pack!(data) |> unpack!
    data = %{"key" => %URI{}}
    assert data == pack!(data) |> unpack!
    data = %URI{host: %URI{host: "example.com"}}
    assert data == pack!(data) |> unpack!
  end

  test "unpack exception" do
    data = pack!(%{"name" => "TestError", "message" => "test error message"})
    exc =
      %Msgpax.Ext{type: Types.ext_type(:exception), data: data}
      |> pack!
      |> unpack!
    assert exc == %ExMsgpax.Exception{message: "test error message", name: "TestError"}
    assert Exception.message(exc) == "TestError: test error message"
  end

  test "unpack undefined exception packed with data" do
    # packは常にdataとmessageの両方を出力する
    for name <- [NoSuchError, "NoSuchError"] do
      data = pack!(%{"name" => name, "data" => %{message: "boom"}, "message" => "boom"})
      packed = pack!(Msgpax.Ext.new(Types.ext_type(:exception), data))
      assert unpack(packed) == {:ok, %ExMsgpax.Exception{name: name, message: "boom"}}
    end
  end

  test "unpack returns error for malformed extension data" do
    no_data = pack!(%{"name" => URI})
    bad_data = pack!(%{"name" => URI, "data" => 1})
    bad_fields = pack!(%{"name" => URI, "data" => [1]})

    for {type, data} <- [
          atom: <<255>>,
          atom: String.duplicate("a", 256),
          naivedatetime: "invalid",
          date: "2020-02-30",
          time: "25:00:00",
          tuple: pack!(1),
          tuple: <<146, 1>>,
          tuple: "",
          struct: pack!(1),
          struct: <<129>>,
          struct: no_data,
          struct: bad_data,
          struct: bad_fields,
          exception: pack!(1),
          exception: <<129>>,
          exception: no_data,
          exception: bad_data,
          exception: bad_fields
        ] do
      ext = Msgpax.Ext.new(Types.ext_type(type), data)

      # トップレベルでも、入れ子になっていてもエラーを返す
      for packed <- [pack!(ext), pack!([ext]), pack!({ext}), pack!(%URI{host: ext})] do
        assert {:error, %Msgpax.UnpackError{reason: {:ext_unpack_failure, ExMsgpax.Unpacker, _}}} =
                 unpack(packed)
        assert_raise Msgpax.UnpackError, fn -> unpack!(packed) end
      end
    end
  end

  describe "struct and exception data" do
    # pack/1 は data にマップ以外を渡せないので、拡張型データを直接作る
    defp ext_with_data(type, name, data) do
      Msgpax.Ext.new(Types.ext_type(type), pack!(%{"name" => name, "data" => data, "message" => "boom"}))
    end

    test "returns error without enumerating data other than plain maps" do
      for data <- [
            # 列挙すると例外が発生する構造体
            %Stream{enum: [1], funs: [1]},
            %File.Stream{path: "no_such_file", modes: [], line_or_bytes: :line, raw: true, node: node()},
            # 列挙すると空になるため、正しいデータと区別できなかったもの
            %Stream{enum: [], funs: []},
            MapSet.new(),
            [],
            [host: "example.com"]
          ],
          {type, name} <- [struct: URI, exception: RuntimeError],
          opts <- [[], [existing_atoms_only: true]] do
        ext = ext_with_data(type, name, data)

        # トップレベルでも、入れ子になっていてもエラーを返す
        for packed <- [pack!(ext), pack!([ext]), pack!({ext}), pack!(%{"key" => ext}), pack!(%URI{host: ext}), pack!(%RuntimeError{message: ext})] do
          assert {:error, %Msgpax.UnpackError{reason: {:ext_unpack_failure, _, _}}} = unpack(packed, opts)
          assert_raise Msgpax.UnpackError, fn -> unpack!(packed, opts) end
        end
      end
    end

    test "keeps fields that contain enumerable structs" do
      for value <- [%Stream{enum: [1], funs: []}, MapSet.new([1]), 1..3] do
        assert unpack(pack!(%URI{host: value})) == {:ok, %URI{host: value}}
        assert unpack(pack!([%URI{host: {value}}])) == {:ok, [%URI{host: {value}}]}
      end
    end

    test "restores undefined structs with any data" do
      for name <- [NoSuchStruct, "name"], data <- [%{"a" => 1}, %{}, [1], 1] do
        assert unpack(pack!(ext_with_data(:struct, name, data))) == {:ok, %ExMsgpax.Struct{name: name, data: data}}
      end
      for data <- [%{"a" => 1}, [1], 1] do
        assert unpack(pack!(ext_with_data(:exception, NoSuchError, data))) == {:ok, %ExMsgpax.Exception{name: NoSuchError, message: "boom"}}
      end
    end

    test "ignores unknown fields" do
      data = %{"host" => "ignored", host: "example.com", no_such_field: 1}
      assert unpack(pack!(ext_with_data(:struct, URI, data))) == {:ok, %URI{host: "example.com"}}
    end
  end

  test "pack returns error for unpackable data" do
    fun = fn -> :ok end
    too_big = 0x1_0000_0000_0000_0000

    for {value, check} <- [
          {fun, &match?(%Protocol.UndefinedError{protocol: Msgpax.Packer, value: ^fun}, &1)},
          {too_big, &match?(%Msgpax.PackError{reason: {:too_big, ^too_big}}, &1)},
          {<<1::3>>, &match?(%Msgpax.PackError{reason: {:not_encodable, <<1::3>>}}, &1)},
          {[1 | 2], &match?(%Msgpax.PackError{reason: {:not_encodable, [1 | 2]}}, &1)}
        ],
        # トップレベルでも、入れ子になっていてもエラーを返す
        data <- [
          value,
          [value],
          {value},
          %{"key" => value},
          %{value => "val"},
          %URI{host: value},
          %RuntimeError{message: value},
          %ExMsgpax.Struct{name: "test", data: value},
          [%{"key" => %URI{host: {value}}}]
        ] do
      refute is_packable?(data)
      assert {:error, exception} = pack(data)
      assert check.(exception)
      assert_raise exception.__struct__, fn -> pack!(data) end
    end
  end

  test "is_packable? returns true for nested packable data" do
    for value <- [nil, :atom, "foo", 1.5, ~D[2020-02-09], {1, 2}, %URI{}, %RuntimeError{}],
        data <- [value, [value], {value}, %{"key" => value}, %{value => "val"}, %URI{host: value}] do
      assert is_packable?(data)
    end
  end

  describe "existing_atoms_only" do
    # アトムを作らずに、アトムの拡張型データを作る
    defp atom_ext(name), do: Msgpax.Ext.new(Types.ext_type(:atom), name)
    defp unknown_name(), do: "unknown_atom_#{System.unique_integer([:positive])}"

    defp named_ext(type, name) do
      data = pack!(%{"name" => atom_ext(name), "data" => %{}, "message" => "boom"})
      Msgpax.Ext.new(Types.ext_type(type), data)
    end

    defp atom_exists?(name) do
      _ = String.to_existing_atom(name)
      true
    rescue
      ArgumentError -> false
    end

    test "returns error for unknown atoms without creating them" do
      builders = [
        &atom_ext/1,
        &[atom_ext(&1)],
        &{atom_ext(&1)},
        &%{atom_ext(&1) => 1},
        &%{"key" => atom_ext(&1)},
        &%URI{host: {atom_ext(&1)}},
        &%RuntimeError{message: atom_ext(&1)},
        &named_ext(:struct, &1),
        &named_ext(:exception, &1),
        &{[named_ext(:struct, &1)]}
      ]

      for build <- builders do
        name = unknown_name()
        packed = pack!(build.(name))

        assert {:error, %Msgpax.UnpackError{}} = unpack(packed, existing_atoms_only: true)
        assert_raise Msgpax.UnpackError, fn -> unpack!(packed, existing_atoms_only: true) end
        refute atom_exists?(name)

        # 既定では従来どおりアトムを作る
        assert {:ok, _} = unpack(packed)
        assert {:ok, _} = unpack(packed, existing_atoms_only: false)
        assert atom_exists?(name)
      end
    end

    test "unpacks data with existing atoms" do
      for data <- [
            :atom,
            {1, [:a, %{b: nil}], true},
            ~D[2020-02-09],
            %URI{host: {:a}},
            %RuntimeError{message: "boom"},
            %ExMsgpax.Struct{name: Foo, data: %{"key" => :atom}}
          ] do
        assert unpack(pack!(data), existing_atoms_only: true) == {:ok, data}
        assert unpack!(pack!(data), existing_atoms_only: true) == data
      end
    end

    test "raises for unknown options" do
      assert_raise ArgumentError, fn -> unpack(<<192>>, existing_atom_only: true) end
    end
  end

  test "pack! raise exception" do
    assert_raise Protocol.UndefinedError, fn ->
      pack!(fn -> :ok end)
    end
  end
end
