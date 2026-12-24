#pragma once
// Only the EL0 issuer constructs this command. Refuel's 104-byte wire
// layout is stable across the console and machine. The suffix is private.
#define BOOK_CONTROL (1UL<<22)
enum { BOOK_DEPOSIT=6, BOOK_BALANCE, BOOK_CLOSE, BOOK_KILL, BOOK_LEND, BOOK_SETTLE, BOOK_LOOKUP,
       BOOK_DIRECT, BOOK_RESERVE, BOOK_GIVE, BOOK_SURRENDER, BOOK_COMPACT, BOOK_EPOCH, BOOK_ACCOUNTS,
       BOOK_CREDIT, BOOK_SNAPSHOT, BOOK_RECEIPT, BOOK_FORGET };
enum { B_OK, B_FUNDED, B_UNFUNDED, B_ACTIVE, B_DUPLICATE, B_CONFLICT,
       B_BUSY, B_FAILED, B_EMPTY, B_RETIRED, B_RESERVED, B_SETTLED, B_MISSING,
       B_STALE, B_RETURNED, B_CONSUMED, B_COMPACTED, B_FULL, B_PREPARED, B_CLAIMED };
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
// The owner supplies the random ticket candidate. Only the committed
// ticket held by the private ledger authorizes a later transfer.
typedef struct {
    unsigned long epoch,target;
    union { char ticket[41]; char outcome[41]; }; // Deposit replies carry no bearer.
    unsigned char delivery; // Reply only. 1 prepared, 2 uncertain.
} GrantMessage;
_Static_assert(sizeof(GrantMessage)==64,"grant wire layout");
static inline int grant_command(unsigned long slot) {
    return (slot>=BOOK_DIRECT && slot<=BOOK_EPOCH) || (slot>=BOOK_CREDIT && slot<=BOOK_FORGET);
}
static inline unsigned long book_suffix(unsigned long slot) {
    return loan_command(slot) ? sizeof(Loan) : grant_command(slot) ? sizeof(GrantMessage) : 0;
}
typedef struct {
    BookCommand command;
    Loan loan;
    GrantMessage grant;
    unsigned long claim; // Only the guest issuer sets this, never a wire field.
    unsigned long retired;  // Query slot is complete. left[1] is its final receipt.
    unsigned long hz,left[2];  // ~0 drained, 0 in transition, otherwise parked ticks
} BookRequest;
// Names only. The cursor is the last name from the preceding page.
typedef struct { char name[4][41]; unsigned count; } AccountPage;
_Static_assert(sizeof(AccountPage)==sizeof(Loan),"book reply capacity");
typedef struct {
    unsigned long status,id,funded,held,spent,available;
    union { Loan loan; AccountPage accounts; };
    GrantMessage grant;
} BookReply;
_Static_assert(sizeof(BookCommand)==104,"account wire layout");
