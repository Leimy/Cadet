// Aligned 64-bit publication words in directional shared pages.
.text
.global acquire_word
acquire_word:
    ldar x0,[x0]
    ret
.global release_word
release_word:
    stlr x1,[x0]
    ret
