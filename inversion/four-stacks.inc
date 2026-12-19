.section .bss.stacks, "aw", %nobits
.balign 16
.global client_a_top, client_b_top, mux_top, worker_a_top, worker_b_top
    .skip 2048
callback_top:
    .skip 2048
client_a_top:
    .skip 4096
client_b_top:
    .skip 2048
cleaner_top:
    .skip 2048
mux_top:
    .skip 4096
worker_a_top:
    .skip 2048
sibling_top:
    .skip 2048
worker_b_top:
