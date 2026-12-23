#pragma once
// Only the EL0 issuer constructs this command. Refuel's 104-byte wire
// layout is stable across the console and machine. The suffix is private.
#define BOOK_CONTROL (1UL<<22)
enum { BOOK_DEPOSIT=6, BOOK_BALANCE, BOOK_CLOSE, BOOK_KILL, BOOK_LEND, BOOK_SETTLE, BOOK_LOOKUP };
enum { B_OK, B_FUNDED, B_UNFUNDED, B_ACTIVE, B_DUPLICATE, B_CONFLICT,
       B_BUSY, B_FAILED, B_EMPTY, B_RETIRED, B_RESERVED, B_SETTLED, B_MISSING };
typedef struct {
    unsigned long slot,ms;
    char sponsor[41],ref[41];
} BookCommand;
// The owner bridge binds a loan to one receiver collection and actor.
typedef struct {
    char peer[41],actor[41],ticket[41];
    unsigned long ms,spent,returned,hz,charge;
} Loan;
_Static_assert(sizeof(Loan)==168,"loan wire layout");
static inline int loan_command(unsigned long slot) {
    return slot>=BOOK_LEND && slot<=BOOK_LOOKUP;
}
typedef struct {
    BookCommand command;
    Loan loan;
    unsigned long retired;  // Query slot is complete. left[1] is its final receipt.
    unsigned long hz,left[2];  // ~0 drained, 0 in transition, otherwise parked ticks
} BookRequest;
typedef struct {
    unsigned long status,id,funded,held,spent,available;
    Loan loan;
} BookReply;
_Static_assert(sizeof(BookCommand)==104,"account wire layout");
