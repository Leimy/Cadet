// A freestanding Ada actor has no exception unwinder. Keep GNAT's run-time
// checks enabled and use the same EL0 fault path as the C actor runtime.
_Noreturn void __gnat_last_chance_handler(const char *source, int line) {
    (void)source;
    (void)line;
    __builtin_trap();
}
