defmodule Membrane.Opus.Native.FECTest do
  use ExUnit.Case, async: true

  alias Membrane.Opus.Decoder.Native, as: Decoder
  alias Membrane.Opus.Encoder.Native, as: Encoder

  @sample_rate 48_000
  @frame_size 960
  @frames 60
  @lost_frames 20..50
  @voip 2048
  @voice 3001

  defp frame(index) do
    for n <- 0..(@frame_size - 1), into: <<>> do
      t = (index * @frame_size + n) / @sample_rate
      envelope = 0.6 + 0.4 * :math.sin(2 * :math.pi() * 3 * t)
      pitch = 180 + 40 * :math.sin(5 * t)

      sample =
        envelope *
          (6_000 * :math.sin(2 * :math.pi() * pitch * t) +
             3_000 * :math.sin(2 * :math.pi() * 440 * t))

      <<round(sample)::signed-little-16>>
    end
  end

  defp new_encoder, do: Encoder.create(@sample_rate, 1, @voip, 32_000, @voice)

  defp encode(encoder) do
    for index <- 0..(@frames - 1) do
      {:ok, packet} = Encoder.encode_packet(encoder, frame(index), @frame_size)
      packet
    end
  end

  defp fec_encoded_packets do
    encoder = new_encoder()
    :ok = Encoder.set_inband_fec(encoder, 1)
    :ok = Encoder.set_packet_loss_perc(encoder, 20)
    encode(encoder)
  end

  defp decoder_before(packets, lost) do
    decoder = Decoder.create(@sample_rate, 1)
    packets |> Enum.take(lost) |> Enum.each(&Decoder.decode_packet(decoder, &1))
    decoder
  end

  defp recover_with_fec(packets, lost),
    do: Decoder.decode_fec(decoder_before(packets, lost), Enum.at(packets, lost + 1), @frame_size)

  defp conceal(packets, lost), do: Decoder.decode_lost(decoder_before(packets, lost), @frame_size)

  defp reference(packets, lost),
    do: Decoder.decode_packet(decoder_before(packets, lost), Enum.at(packets, lost))

  defp total_error(packets, recover) do
    Enum.sum_by(@lost_frames, fn lost ->
      error_energy(recover.(packets, lost), reference(packets, lost))
    end)
  end

  defp error_energy(pcm, reference) do
    Enum.zip_reduce(samples(pcm), samples(reference), 0, fn a, b, acc ->
      acc + (a - b) * (a - b)
    end)
  end

  defp samples(pcm), do: for(<<s::signed-little-16 <- pcm>>, do: s)

  test "set_inband_fec and set_packet_loss_perc accept valid values" do
    encoder = new_encoder()

    assert :ok = Encoder.set_inband_fec(encoder, 0)
    assert :ok = Encoder.set_inband_fec(encoder, 1)
    assert :ok = Encoder.set_inband_fec(encoder, 2)
    assert :ok = Encoder.set_packet_loss_perc(encoder, 0)
    assert :ok = Encoder.set_packet_loss_perc(encoder, 100)
  end

  test "set_inband_fec and set_packet_loss_perc reject invalid values" do
    encoder = new_encoder()

    assert {:error, :"Bad argument"} = Encoder.set_inband_fec(encoder, 3)
    assert {:error, :"Bad argument"} = Encoder.set_packet_loss_perc(encoder, 101)
  end

  test "decode_fec returns a frame of the requested size" do
    pcm = recover_with_fec(fec_encoded_packets(), 30)

    assert byte_size(pcm) == @frame_size * 2
  end

  test "decode_fec recovers lost frames much closer than concealment when the encoder adds FEC" do
    packets = fec_encoded_packets()

    assert total_error(packets, &recover_with_fec/2) * 2 < total_error(packets, &conceal/2)
  end

  test "decode_fec conceals the frame when the packet carries no FEC" do
    packets = encode(new_encoder())

    assert recover_with_fec(packets, 30) == conceal(packets, 30)
  end

  test "decode_fec raises on a packet with the wrong number of channels" do
    stereo_encoder = Encoder.create(@sample_rate, 2, @voip, 64_000, @voice)
    silence = :binary.copy(<<0::signed-little-16>>, @frame_size * 2)
    {:ok, packet} = Encoder.encode_packet(stereo_encoder, silence, @frame_size)

    assert_raise ErlangError, ~r/invalid number of channels/, fn ->
      Decoder.decode_fec(Decoder.create(@sample_rate, 1), packet, @frame_size)
    end
  end
end
