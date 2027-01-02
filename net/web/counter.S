.text
.global web_counter
web_counter:
    isb
    mrs x0,cntvct_el0
    ret
