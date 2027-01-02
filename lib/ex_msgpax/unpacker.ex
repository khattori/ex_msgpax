defmodule ExMsgpax.Unpacker do
  @behaviour Msgpax.Ext.Unpacker
  require ExMsgpax.Types
  import ExMsgpax.Types

  #
  # 不正なデータの場合は :error を返す
  # (Msgpaxが %Msgpax.UnpackError{reason: {:ext_unpack_failure, _, _}} に変換する)
  #
  @impl true
  def unpack(ext), do: unpack(ext, __MODULE__)

  @doc false
  def to_atom(data), do: String.to_atom(data)

  #
  # unpackerは入れ子のデータの復元とアトムの変換(to_atom/1)に使うモジュール
  #
  @doc false
  def unpack(%Msgpax.Ext{type: ext_type(:atom), data: data}, unpacker) do
    {:ok, unpacker.to_atom(data)}
  rescue
    # 不正なUTF-8、長さの上限(255文字)を超えている、または許可されていないアトムの場合
    _ in [ArgumentError, SystemLimitError] -> :error
  end

  def unpack(%Msgpax.Ext{type: ext_type(:naivedatetime), data: data}, _unpacker) do
    data |> NaiveDateTime.from_iso8601() |> ok_or_error()
  end

  def unpack(%Msgpax.Ext{type: ext_type(:date), data: data}, _unpacker) do
    data |> Date.from_iso8601() |> ok_or_error()
  end

  def unpack(%Msgpax.Ext{type: ext_type(:time), data: data}, _unpacker) do
    data |> Time.from_iso8601() |> ok_or_error()
  end

  def unpack(%Msgpax.Ext{type: ext_type(:tuple), data: data}, unpacker) do
    case Msgpax.unpack(data, ext: unpacker) do
      {:ok, list} when is_list(list) -> {:ok, List.to_tuple(list)}
      _ -> :error
    end
  end

  def unpack(%Msgpax.Ext{type: ext_type(:struct), data: data}, unpacker) do
    #
    # nameに対応する構造体が定義されていない場合、Structデータを返す
    #
    case Msgpax.unpack(data, ext: unpacker) do
      {:ok, %{"name" => name, "data" => data}} when is_atom(name) ->
        with :undefined <- build_struct(name, data) do
          {:ok, %ExMsgpax.Struct{name: name, data: data}}
        end
      {:ok, %{"name" => name, "data" => data}} ->
        {:ok, %ExMsgpax.Struct{name: name, data: data}}
      _ ->
        :error
    end
  end

  def unpack(%Msgpax.Ext{type: ext_type(:exception), data: data}, unpacker) do
    #
    # 定義されていない例外の場合、Exceptionデータを返す
    #
    case Msgpax.unpack(data, ext: unpacker) do
      {:ok, %{"name" => name, "data" => data} = payload} when is_atom(name) ->
        with :undefined <- build_struct(name, data) do
          {:ok, %ExMsgpax.Exception{name: name, message: Map.get(payload, "message", "")}}
        end
      {:ok, %{"name" => name, "message" => message}} ->
        {:ok, %ExMsgpax.Exception{name: name, message: message}}
      _ ->
        :error
    end
  end

  def unpack(%Msgpax.Ext{} = ext, _unpacker), do: {:ok, ext}

  defp ok_or_error({:ok, _} = ok), do: ok
  defp ok_or_error({:error, _}), do: :error

  #
  # pack/1 は data を必ずマップにするので、マップ以外は不正なデータとして扱う
  # (struct/2 に渡すと列挙されるため、渡す前に調べる)
  #
  defp build_struct(name, data) do
    template = struct(name)
    if is_map(data) and not is_struct(data), do: {:ok, struct(template, data)}, else: :error
  rescue
    UndefinedFunctionError -> :undefined
  end
end

defmodule ExMsgpax.Unpacker.ExistingAtoms do
  @moduledoc false
  # 既存のアトムだけを許可し、未知のアトムを含むデータはエラーにする
  @behaviour Msgpax.Ext.Unpacker

  @impl true
  def unpack(ext), do: ExMsgpax.Unpacker.unpack(ext, __MODULE__)

  def to_atom(data), do: String.to_existing_atom(data)
end
