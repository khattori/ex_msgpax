defmodule ExMsgpax do
  @moduledoc """
  Packs and unpacks Elixir terms using MessagePack.

  ExMsgpax extends `Msgpax` with extension types, so that Elixir types which
  plain MessagePack cannot represent, such as atoms, tuples and structs, are
  restored to their original types.

      iex> packed = ExMsgpax.pack!({1, :a, ~D[2020-02-09]})
      iex> ExMsgpax.unpack!(packed)
      {1, :a, ~D[2020-02-09]}

  Use `ExMsgpax.unpack/2` rather than `Msgpax.unpack/2` to restore the data. The
  latter returns extension types as `Msgpax.Ext` structs.

  ## Supported types

  In addition to the types supported by `Msgpax`, the following types are packed
  as extension types:

  | Type            | Code | Remarks                                                                |
  | --------------- | ---- | ---------------------------------------------------------------------- |
  | Atom            | 0    | `nil`, `true` and `false` use the native MessagePack types             |
  | `NaiveDateTime` | 1    |                                                                        |
  | `Date`          | 2    |                                                                        |
  | `Time`          | 3    |                                                                        |
  | Tuple           | 4    |                                                                        |
  | Struct          | 5    | Restored as `ExMsgpax.Struct` if the struct is not defined             |
  | Exception       | 6    | Restored as `ExMsgpax.Exception` if the exception is not defined       |

  Structs that implement the `Msgpax.Packer` protocol are packed by that
  implementation instead of code 5. `DateTime` is packed as a MessagePack
  timestamp by `Msgpax`.

  `ExMsgpax.Exception` only keeps the name and the message. Other fields of the
  original exception are lost.

  Codes 16 to 127 are available for your own data. They are returned as
  `Msgpax.Ext` structs:

      iex> ext = Msgpax.Ext.new(99, "opaque data")
      iex> ext |> ExMsgpax.pack!() |> ExMsgpax.unpack!()
      Msgpax.Ext.new(99, "opaque data")

  When you exchange data with other languages, the other side has to interpret
  these codes. Atom keys are packed as extension types too, so prefer string keys
  in maps for interoperability.

  ## Error handling

  `pack/1` and `unpack/2` return `{:error, exception}` for data they cannot
  handle. `pack!/1` and `unpack!/2` raise the same exception.

    * `Msgpax.UnpackError` - the packed data is malformed.
    * `Msgpax.PackError` - the value cannot be encoded, such as integers of 2^64
      or larger, bitstrings that are not binaries, and improper lists.
    * `Protocol.UndefinedError` - the type is not supported, such as functions
      and PIDs.

  For example:

      iex> {:error, exception} = ExMsgpax.pack({[1 | 2]})
      iex> exception
      %Msgpax.PackError{reason: {:not_encodable, [1 | 2]}}

  `pack/1` still raises if a struct has invalid field values, for example a `Date`
  whose month is a string.

  ## Untrusted input

  By default, unpacking creates the atoms contained in the data, which allows
  untrusted input to exhaust the atom table and crash the VM. Pass
  `existing_atoms_only: true` for such input:

      iex> packed = Msgpax.pack!(Msgpax.Ext.new(0, "no_such_atom_in_this_vm"))
      iex> {:error, exception} = ExMsgpax.unpack(packed, existing_atoms_only: true)
      iex> exception.__struct__
      Msgpax.UnpackError

  See `unpack/2` for the restrictions of this option.

  ## Embedding packed data

  `ExMsgpax.Data` holds data that is already packed. It can be placed inside other
  data without being packed twice, and is unpacked to its content:

      iex> data = ExMsgpax.Data.new({1, 2})
      iex> [data] |> ExMsgpax.pack!() |> ExMsgpax.unpack!()
      [{1, 2}]
  """
  require ExMsgpax.Types
  import ExMsgpax.Types

  @typedoc "An option for `unpack/2` and `unpack!/2`."
  @type unpack_option :: {:existing_atoms_only, boolean}

  @doc """
  Packs `data` into a binary.

  Returns `{:ok, binary}`, or `{:error, exception}` if `data` cannot be packed.

  ## Examples
      iex> pack("hello")
      {:ok, <<165, 104, 101, 108, 108, 111>>}
  """
  @spec pack(term) :: {:ok, binary} | {:error, Msgpax.PackError.t() | Exception.t()}
  def pack(data) do
    ext_pack(data)
    |> Msgpax.pack(iodata: false)
  rescue
    # 入れ子のデータは内部で Msgpax.pack! されるため、その例外をエラーとして返す
    exception in Msgpax.PackError ->
      {:error, exception}
    exception in Protocol.UndefinedError ->
      case exception do
        %{protocol: Msgpax.Packer} -> {:error, exception}
        _ -> reraise exception, __STACKTRACE__
      end
  end

  @doc """
  Works like `pack/1`, but raises in case of errors.

  ## Examples
      iex> pack!(9999)
      <<205, 39, 15>>
  """
  @spec pack!(term) :: binary
  def pack!(data) do
    case pack(data) do
      {:ok, packed} -> packed
      {:error, exception} -> raise exception
    end
  end

  defp ext_pack(%ExMsgpax.Struct{name: name, data: data}) do
    %ExMsgpax.Struct{name: ext_pack(name), data: ext_pack(data)}
  end
  defp ext_pack(data) when is_struct(data) do
    cond do
      not is_nil(Msgpax.Packer.impl_for(data)) -> data
      is_exception(data) ->
        data = Msgpax.pack! %{"name" => ext_pack(data.__struct__), "data" => ext_pack(Map.from_struct(data)), "message" => Exception.message(data)}, iodata: false
        Msgpax.Ext.new(ext_type(:exception), data)
      true ->
        data = Msgpax.pack! %{"name" => ext_pack(data.__struct__), "data" => ext_pack(Map.from_struct(data))}, iodata: false
        Msgpax.Ext.new(ext_type(:struct), data)
    end
  end
  defp ext_pack(data) when is_list(data) do
    if List.improper?(data) do
      raise Msgpax.PackError, reason: {:not_encodable, data}
    end
    Enum.map(data, &ext_pack/1)
  end
  defp ext_pack(data) when is_map(data), do: Map.new(data, fn {k, v} -> {ext_pack(k), ext_pack(v)} end)
  defp ext_pack(data) when is_tuple(data), do: data |> Tuple.to_list() |> Enum.map(&ext_pack/1) |> List.to_tuple()
  defp ext_pack(atom) when is_atom(atom) and not is_nil(atom) and not is_boolean(atom) do
    Msgpax.Ext.new(ext_type(:atom), to_string(atom))
  end
  defp ext_pack(data), do: data

  @doc """
  Unpacks `data`.

  By default, atoms in `data` are created if they do not exist yet. Atoms are
  never garbage collected, so untrusted input can exhaust the atom table and
  crash the VM. Use `existing_atoms_only: true` for such input.

  ## Options

    * `:existing_atoms_only` - if `true`, returns an error when `data` contains
      an atom that does not exist yet, including struct and exception names.
      Names unknown to the receiver are therefore not restored as
      `ExMsgpax.Struct` or `ExMsgpax.Exception`. Note that the atoms of a module
      may not exist until the module is loaded. Defaults to `false`.

  ## Examples
      iex> unpack(<<192>>)
      {:ok, nil}

      iex> pack!({:ok, 1}) |> unpack(existing_atoms_only: true)
      {:ok, {:ok, 1}}
  """
  @spec unpack(iodata, [unpack_option]) :: {:ok, term} | {:error, Msgpax.UnpackError.t()}
  def unpack(data, opts \\ []), do: Msgpax.unpack(data, ext: unpacker(opts))

  @doc """
  Works like `unpack/2`, but raises in case of errors.

  ## Examples
      iex> unpack!(<<195>>)
      true
  """
  @spec unpack!(iodata, [unpack_option]) :: term
  def unpack!(data, opts \\ []), do: Msgpax.unpack!(data, ext: unpacker(opts))

  # オプション名の誤りで保護が無効にならないよう、未知のオプションは例外にする
  defp unpacker(opts) do
    case Keyword.validate!(opts, existing_atoms_only: false)[:existing_atoms_only] do
      true -> ExMsgpax.Unpacker.ExistingAtoms
      false -> ExMsgpax.Unpacker
    end
  end

  @doc """
  Returns `true` if `data`, including all nested values, can be packed.

  This actually packs the data. If you need the packed result as well,
  call `pack/1` directly and check its return value.

  Raises if a struct has invalid field values, as `pack/1` does.

  ## Examples
      iex> is_packable?(123)
      true

      iex> is_packable?([fn -> :ok end])
      false

      iex> is_packable?(%RuntimeError{})
      true

      iex> is_packable?(1..5)
      true

      iex> is_packable?(fn -> :ok end)
      false

      iex> is_packable?(1..5 |> Stream.take(1))
      false
  """
  @spec is_packable?(term) :: boolean
  def is_packable?(data) do
    match?({:ok, _}, pack(data))
  end
end
