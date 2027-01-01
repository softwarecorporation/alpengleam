# A freestanding i386 client. Modern libc can choose futex_time64 instead of
# the original syscall used by Steam, so issue that call directly.
.global _start
.text
_start:
    mov $199, %eax             # getuid32
    int $0x80
    mov $1, %ebx
    cmp $770, %eax
    jne exit

    push $0                    # aligned futex with no waiters
    mov %esp, %ebx
    mov $129, %ecx             # FUTEX_WAKE_PRIVATE
    mov $2147483647, %edx
    mov $240, %eax             # futex, not futex_time64 (422)
    int $0x80
    neg %eax                   # zero wakes on success, errno on failure
    mov %eax, %ebx
exit:
    mov $1, %eax               # exit
    int $0x80
.section .note.GNU-stack,"",@progbits
