module Membrane.Opus.Decoder.Native

state_type "State"

spec create(sample_rate :: int, channels :: int) :: state

spec decode_packet(state, payload) :: payload

spec decode_lost(state, frame_size :: int) :: payload

spec decode_fec(state, payload, frame_size :: int) :: payload
