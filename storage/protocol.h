// Private serial channel bound to one named Space. Little-endian 64-bit words.
// READ_TOTAL (Lua) or READ_AARCH64 (native), frequency in Hz
// -> [revision, disposition or zero for a grant, total]. LOAD -> LiveRequest.
// PUT + [revision, status, value, reads, spent, returned] -> disposition.
// DONE + [revision, disposition, value, loads, spent] -> acknowledgement.
enum { READ_TOTAL=0x43414445540201UL, LOAD_PROGRAM, PUT_TOTAL, DONE, READ_AARCH64 };
enum { STORED=1, RECOVERED, STALE, EXHAUSTED, FAULT, HELD, UNFUNDED, WRONG_RUNTIME, FORFEITED };
