// Negative tests in the unprivileged policy ELF only. The fixture places
// the first child in slot 1. Its backing is mapped for EL1 only, even
// while this actor holds a run right. See Regions.Backing.
.text
.global read_test, write_test
read_test:
    ldr x0,=0x4022c000
    ldr x1,[x0]
    ret
write_test:
    ldr x0,=0x40237ff8
    str xzr,[x0]
    ret
