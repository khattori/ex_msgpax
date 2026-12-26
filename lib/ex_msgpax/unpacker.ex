defmodule ExMsgpax.Unpacker do
  @behaviour Msgpax.Ext.Unpacker
  require ExMsgpax.Types
  import ExMsgpax.Types

  #
  # 不正なデータの場合は :error を返す
  # (Msgpaxが %Msgpax.UnpackError{reason: {:ext_unpack_failure, _, _}} に変換する)
  #
  @impl true
  def unpack(%Msgpax.Ext{type: ext_type(:atom), data: data}) do
    {:ok, String.to_atom(data)}
  rescue
    # 不正なUTF-8、または長さの上限(255文字)を超えている場合
    _ in [ArgumentError, SystemLimitError] -> :error
  end

  def unpack(%Msgpax.Ext{type: ext_type(:naivedatetime), data: data}) do
    data |> NaiveDateTime.from_iso8601() |> ok_or_error()
  end

  def unpack(%Msgpax.Ext{type: ext_type(:date), data: data}) do
    data |> Date.from_iso8601() |> ok_or_error()
  end

  def unpack(%Msgpax.Ext{type: ext_type(:time), data: data}) do
    data |> Time.from_iso8601() |> ok_or_error()
  end

  def unpack(%Msgpax.Ext{type: ext_type(:tuple), data: data}) do
    case unpack_content(data) do
      {:ok, list} when is_list(list) -> {:ok, List.to_tuple(list)}
      _ -> :error
    end
  end

  def unpack(%Msgpax.Ext{type: ext_type(:struct), data: data}) do
    #
    # nameに対応する構造体が定義されていない場合、Structデータを返す
    #
    case unpack_content(data) do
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

  def unpack(%Msgpax.Ext{type: ext_type(:exception), data: data}) do
    #
    # 定義されていない例外の場合、Exceptionデータを返す
    #
    case unpack_content(data) do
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

  def unpack(%Msgpax.Ext{} = ext), do: {:ok, ext}

  defp unpack_content(data), do: Msgpax.unpack(data, ext: __MODULE__)

  defp ok_or_error({:ok, _} = ok), do: ok
  defp ok_or_error({:error, _}), do: :error

  defp build_struct(name, data) do
    {:ok, struct(name, data)}
  rescue
    UndefinedFunctionError -> :undefined
    # dataがフィールドの集まりでない場合
    _ in [Protocol.UndefinedError, FunctionClauseError] -> :error
  end
end
