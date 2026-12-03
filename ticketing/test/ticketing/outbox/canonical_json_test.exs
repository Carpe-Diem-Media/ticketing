defmodule Ticketing.Outbox.CanonicalJSONTest do
  use ExUnit.Case, async: true

  alias Ticketing.Outbox.CanonicalJSON

  @contract_path Path.expand(
                   "../../../../authority/contracts/SEC-1/extracted/SEC-1_Contract_v3.5.0.json",
                   __DIR__
                 )
  @vectors @contract_path
           |> File.read!()
           |> Jason.decode!()
           |> get_in(["crypto_primitives", "canonical_json", "conformance_vectors"])

  test "sorts object keys by UTF-16 code units" do
    assert {:ok, ~s({"💩":1,"":2})} = CanonicalJSON.encode(%{"" => 2, "💩" => 1})
  end

  test "matches the installed SEC-1 JCS vectors byte-for-byte and by SHA-256" do
    assert Enum.map(@vectors, & &1["id"]) ==
             Enum.map(1..10, &"JCS-#{String.pad_leading(to_string(&1), 4, "0")}")

    Enum.each(@vectors, fn vector ->
      input = Jason.decode!(vector["input_json_text"])

      assert {:ok, canonical_json} = CanonicalJSON.encode(input)
      assert canonical_json == vector["expected_canonical_json"], vector["id"]

      assert Base.url_encode64(canonical_json, padding: false) ==
               vector["expected_utf8_bytes_b64url"],
             vector["id"]

      assert :crypto.hash(:sha256, canonical_json)
             |> Base.encode16(case: :lower) == vector["expected_sha256_hex"],
             vector["id"]
    end)
  end

  test "uses lowercase hexadecimal escapes for control characters in values and keys" do
    expected =
      ~S("\u0000\u0001\u0002\u0003\u0004\u0005\u0006\u0007\b\t\n\u000b\f\r\u000e\u000f\u0010\u0011\u0012\u0013\u0014\u0015\u0016\u0017\u0018\u0019\u001a\u001b\u001c\u001d\u001e\u001f")

    assert {:ok, ^expected} = CanonicalJSON.encode(List.to_string(Enum.to_list(0..31)))
    assert {:ok, ~S({"\u000f":1})} = CanonicalJSON.encode(%{<<15>> => 1})
  end

  test "rejects terms outside the JSON value model" do
    assert {:error, :unsupported_value} = CanonicalJSON.encode(%{value: :not_json})
    assert {:error, :unsupported_value} = CanonicalJSON.encode([:valid_prefix | :improper_tail])
  end

  test "formats binary64 numbers at ECMAScript notation boundaries" do
    assert {:ok, "0"} = CanonicalJSON.encode(-0.0)
    assert {:ok, "1.5"} = CanonicalJSON.encode(1.5)
    assert {:ok, "100"} = CanonicalJSON.encode(100.0)
    assert {:ok, "0.000001"} = CanonicalJSON.encode(1.0e-6)
    assert {:ok, "1e-7"} = CanonicalJSON.encode(1.0e-7)
    assert {:ok, "100000000000000000000"} = CanonicalJSON.encode(1.0e20)
    assert {:ok, "1e+21"} = CanonicalJSON.encode(1.0e21)
    assert {:error, :unsupported_value} = CanonicalJSON.encode(9_007_199_254_740_993)
    assert {:ok, "9007199254740992"} = CanonicalJSON.encode(9_007_199_254_740_992)
    assert {:ok, "-9007199254740992"} = CanonicalJSON.encode(-9_007_199_254_740_992)
    assert {:ok, _} = CanonicalJSON.encode(1_152_921_504_606_846_976)
  end
end
