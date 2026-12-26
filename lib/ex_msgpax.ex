defmodule ExMsgpax do
  @moduledoc """
  Documentation for ExMsgpax.
  """
  require ExMsgpax.Types
  import ExMsgpax.Types

  @doc """
  ## Examples
      iex> pack("hello")
      {:ok, <<165, 104, 101, 108, 108, 111>>}
  """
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
  ## Examples
      iex> pack!(9999)
      <<205, 39, 15>>
  """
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
  ## Examples
      iex> unpack(<<192>>)
      {:ok, nil}
  """
  def unpack(data), do: Msgpax.unpack(data, ext: ExMsgpax.Unpacker)

  @doc """
      iex> unpack!(<<195>>)
      true
  """
  def unpack!(data), do: Msgpax.unpack!(data, ext: ExMsgpax.Unpacker)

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
  def is_packable?(data) do
    match?({:ok, _}, pack(data))
  end
end
