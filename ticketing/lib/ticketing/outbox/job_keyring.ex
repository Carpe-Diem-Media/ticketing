defmodule Ticketing.Outbox.JobKeyring do
  @moduledoc false

  @doc """
  Loads mounted release keys. The signing file contains a base64 Ed25519 seed.
  The verification file contains a JSON map of key IDs to base64 public keys.
  A key ID is the lowercase SHA-256 digest of its raw public key.
  """
  def load_references!(signing_ref, verification_ref) do
    with {:ok, encoded_seed} <- read_reference(signing_ref),
         {:ok, <<_::256>> = seed} <- Base.decode64(encoded_seed, ignore: :whitespace),
         {:ok, encoded_keys} <- read_reference(verification_ref),
         {:ok, keys} when is_map(keys) <- Jason.decode(encoded_keys),
         {:ok, keyset} <- decode_keyset(keys),
         {public_key, ^seed} <- :crypto.generate_key(:eddsa, :ed25519, seed),
         id = key_id(public_key),
         ^public_key <- Map.get(keyset, id) do
      {{id, seed}, keyset}
    else
      _invalid -> raise ArgumentError, "Outbox signing or verification reference is invalid"
    end
  end

  defp read_reference(path) when is_binary(path) and path != "", do: File.read(path)
  defp read_reference(_missing), do: :error

  defp decode_keyset(keys) do
    Enum.reduce_while(keys, {:ok, %{}}, fn
      {id, encoded}, {:ok, keyset} when is_binary(encoded) ->
        with {:ok, <<_::256>> = key} <- Base.decode64(encoded),
             true <- id == key_id(key) do
          {:cont, {:ok, Map.put(keyset, id, key)}}
        else
          _invalid ->
            {:halt, :error}
        end

      _entry, _acc ->
        {:halt, :error}
    end)
  end

  def key_id(public_key), do: :sha256 |> :crypto.hash(public_key) |> Base.encode16(case: :lower)

  @doc false
  def sign({id, <<_::256>> = private_key}, input) when is_binary(id) do
    {:ok, id, :crypto.sign(:eddsa, :none, input, [private_key, :ed25519])}
  end

  def sign(_unavailable, _input), do: :error

  @doc false
  def verify(keyset, input, id, <<_::512>> = signature) when is_map(keyset) do
    case Map.get(keyset, id) do
      <<_::256>> = key -> :crypto.verify(:eddsa, :none, input, signature, [key, :ed25519])
      _unavailable -> false
    end
  end

  def verify(_keyset, _input, _id, _signature), do: false
end
