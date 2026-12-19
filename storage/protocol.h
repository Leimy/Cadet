// Private serial channel bound to one named Space. Little-endian 64-bit words.
// READ -> [revision, found, total]. LOAD -> LiveRequest header and bytecode.
// PUT + [revision, status, value, reads, spent, returned] -> disposition.
// DONE + [revision, disposition, value, loads, spent] -> acknowledgement.
enum { READ_TOTAL=0x43414445540101UL, LOAD_PROGRAM, PUT_TOTAL, DONE };
enum { STORED=1, RECOVERED, STALE, EXHAUSTED, FAULT, DUPLICATE };
