# Pending issues

- [ ] Investigate noisy MTP logs during enable/disable transitions with an OrangeFox developer.
- [ ] Investigate the “Reflash current OrangeFox” error.
- [ ] Audit agate KeyMint/TEE decryption values and RPMB permissions against the ROM.
      The recovery already has `prepdecrypt-agate.sh`; it reads release 17 and the
      patch levels from the installed ROM. The live `/sbin/foxstart.sh` then prefers
      `ro.vendor.build.version.release` (12) over the system release (17) and resets
      `ro.build.version.release` to 12. The device tree now saves the detected system
      release and restores it after foxstart publishes its ROM-detection result,
      without modifying or patching the OrangeFox source repo. Agate uses `/dev/rpmb0`
      (system:system, 0660); the Qualcomm-style `/dev/0:0:0:49476` node is absent.

## Patch validation in progress

- [ ] Build/test the agate release guard and recovery-owned fscrypt session keyring
      launcher (named child keyring under a fresh session) with all three remaining
      patches disabled:
      `vold_metadata_no_checkpoint.patch`, `vold_fscrypt_keyring.patch`, and
      `no_password_hang.patch`.
- [ ] Verify `ro.build.version.release` ends at the installed system release and
      check decryption, password entry, and recovery behavior.
- [ ] If anything fails, identify and fix the root cause in the device tree/source;
      re-enable only a patch needed to isolate the failing behavior.
