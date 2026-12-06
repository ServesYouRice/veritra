# Genuine OpenMLS 0.9.2 state, wire and exporter fixtures

Written on 2026-12-06 by the OpenMLS 0.9.2 / `openmls_rust_crypto` 0.6.0
build (commit 2f7b1082: origin/main plus the curve25519-dalek 5.1.0 bump),
before the move to OpenMLS 0.10.0-rc.1 (D144). `generator.rs` is the
archived generator; it ran once as an ignored integration test of that
build and is not part of the crate. Do not regenerate these files with a
later build: `tests/openmls_0_9_state.rs` needs input that OpenMLS 0.9
wrote.

All identities, messages and state keys are synthetic. `manifest.json`
records the fixed keys, the expected exporter outputs and the SHA-256 of
each file. No real device, account, credential or user message appears
here.

- `s-records.bin` (`acct_fx09s`/`dev_s`, key `0x75` × 32) and
  `q-records.bin` (`acct_fx09q`/`dev_q`, key `0x76` × 32): format-4 sealed
  records at generation 1, as `u32 BE length || bytes` items, the root
  first.
- `conv_alpha`: S created it and added P and Q; one message each way. Q then
  removed P (`alpha-q-removes-p.bin`) and sent `alpha-q-after.bin`; S had
  not yet read P's last message (`alpha-p-pending.bin`) nor the removal
  when it sealed. `alpha_c7_root_after_removal` is Q's C7 exporter root of
  that removal, computed by 0.9.
- `conv_beta`: Q created it and added S; S staged a self-update it never
  merged (`beta-s-staged-update.bin` is its commit).
- `conv_delta`: a C4 record group S created and added Q to.
- `grp_call_fx09`: a B6 call group (call `call_fx09`) with S and Q;
  `b6_key_*` are the media keys 0.9 derived.
- `s-unclaimed-key-package.bin`: a key package of S nobody used.

One-off check, not repeated in CI (the 0.9 build is gone from the tree):
on 2026-12-06 the 0.9.2 build restored `q-records.bin`, read messages and
applied a self-update and an add commit that the 0.10.0-rc.1 build made
from the restored `s-records.bin`, and added a 0.10.0-rc.1 key package.
