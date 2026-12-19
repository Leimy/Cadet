.section .rodata.chunks, "a"
.global lua_start, lua_end, fnl_start, fnl_end
lua_start: .incbin "build/policy/choose.luac"
lua_end:
#ifndef FENNEL_CHUNK
#define FENNEL_CHUNK "build/policy/fennel.luac"
#endif
fnl_start: .incbin FENNEL_CHUNK
fnl_end:

// Newlib's unreachable OS hooks. Any attempt is a policy fault.
.section .text.unsupported, "ax"
.global _exit, _kill, _getpid, _sbrk, _close, _lseek, _read, _write, _fstat, _isatty
_exit:
_kill:
_getpid:
_sbrk:
_close:
_lseek:
_read:
_write:
_fstat:
_isatty:
    brk #1
