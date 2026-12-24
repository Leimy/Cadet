# Keel and Cadet

- Keep Keel a small SPARK microkernel. Use only the necessary AArch64 assembly at the machine boundary. Keep privileged boot, mapping and trap handling free of C. The reference kernel is in [kernel/initial](kernel/initial/README.md). The older mixed clerk/UDP, disk and SQL images still have privileged C and need migration.
- Keep scheduling policy, drivers, loaders, Spaces, accounting policy and applications in isolated user space. C is acceptable in user mode and on the host. Preserve capability checks at the kernel boundary regardless of the caller's language.
- For safety changes, state the invariant and connect the TLA+ model, Lean theorem and GNATprove contracts to the implementation. Run the relevant checks and report their scope, trusted assumptions and remaining gaps. See [verification](VERIFICATION.md#exclusive-dispatch) and [language policy](LANGUAGE.md).
