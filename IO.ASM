; ============================================================
; IO.ASM - NetDOS I/O subsystem
;   Screen      : BIOS INT 10h
;   Keyboard    : BIOS INT 16h
;   Timer       : PIT channel 0, BIOS default 18.2 Hz
;   ATA/IDE PIO : LBA28, 512-byte sectors
; Target: 8086/8088, BITS 16
; NDSIS v1.0 §6 (§01-§0D), §7;  NETDOS.md §6, §7
; ============================================================

; ---- ATA primary channel ports ----
ATA_DATA       equ 0x1F0
ATA_ERR        equ 0x1F1
ATA_SECCOUNT   equ 0x1F2
ATA_LBA_LO     equ 0x1F3
ATA_LBA_MID    equ 0x1F4
ATA_LBA_HI     equ 0x1F5
ATA_DRIVE      equ 0x1F6
ATA_STATUS     equ 0x1F7
ATA_CMD        equ 0x1F7

ATA_CMD_READ   equ 0x20
ATA_CMD_WRITE  equ 0x30
ATA_CMD_IDENT  equ 0xEC

; Clear screen: set video mode 3 (80x25 color text), home cursor.
; Mirrors NDSIS §04 SCR_CLEAR (BIOS path).
; Input: none
; Clobbers: AX
io_scr_clear:
    push ax
    mov ax, 0x0003
    int 0x10
    pop ax
    ret

; Write one character at cursor and advance.
; Input: AL = character
; Handles \r (0Dh), \n (0Ah), \b (08h), \t (09h).
; Other chars go through INT 10h / AH=0Eh teletype.
; NDSIS §02 SCR_WRITE_CHAR.
; Clobbers: AX, BX
io_scr_putc:
    push ax
    push bx

    cmp al, 0x0D
    je .cr
    cmp al, 0x0A
    je .lf
    cmp al, 0x08
    je .bs
    cmp al, 0x09
    je .tab

    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp .done

.cr:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    xor dl, dl
    mov ah, 0x02
    xor bh, bh
    int 0x10
    jmp .done

.lf:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    inc dh
    cmp dh, 24
    jbe .lf_ok
    mov ah, 0x06
    mov al, 1
    mov bh, 0x07
    mov cx, 0x0000
    mov dx, 0x184F
    int 0x10
    mov dh, 24
.lf_ok:
    mov ah, 0x02
    xor bh, bh
    int 0x10
    jmp .done

.bs:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    test dl, dl
    jz .done
    dec dl
    mov ah, 0x02
    xor bh, bh
    int 0x10
    jmp .done

.tab:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    mov al, dl
    and al, 7
    neg al
    add al, 8
    xor cx, cx
    mov cl, al
.tab_loop:
    mov ah, 0x0E
    mov al, ' '
    mov bx, 0x0007
    int 0x10
    loop .tab_loop

.done:
    pop bx
    pop ax
    ret

; Write NUL-terminated string (kernel-internal helper).
; Input: DS:SI -> string
; Clobbers: AX, SI
io_scr_puts:
    push ax
    push si
.loop:
    lodsb
    test al, al
    jz .done
    call io_scr_putc
    jmp .loop
.done:
    pop si
    pop ax
    ret

; Write $-terminated string (NDSIS §09 SCR_WRITE_STRING).
; Input: DS:SI -> string
; Clobbers: AX, SI
io_scr_puts_dollar:
    push ax
    push si
.loop:
    lodsb
    cmp al, '$'
    je .done
    test al, al
    jz .done
    call io_scr_putc
    jmp .loop
.done:
    pop si
    pop ax
    ret

; Blocking read one key. Returns AL = ASCII char.
; Extended keys: BIOS returns AL=0/E0h and the next call returns the
; scan code (per NDSIS §01 note).
; Input: none
; Output: AL = char
; Clobbers: AX
io_kbd_read:
    mov ah, 0x00
    int 0x16
    ret

; INT 08h is hooked by KERNEL.ASM (kernel_irq0 chains to BIOS).
; We keep the BIOS default PIT channel 0 rate (18.2 Hz) and do not
; reprogram it.  This routine exists so KERNEL.ASM's startup sequence
; has a stable call target.
io_timer_init:
    ret

; Contract:
;   CX = LBA[15:0]
;   DX = LBA[27:16]    ; MUST be 0 for LBA < 65536
;   ES:BX = 512-byte buffer
;   CF = 0 success, CF = 1 error/timeout
; Preserves general registers.
; NOTE: ata_buf / ata_buf_seg / ata_lba live in KERNEL.ASM's .data
; section. Kernel DS is 0B00h, so plain [ata_buf] works.

ata_read:
    push ax
    push bx
    push cx
    push dx
    push di
    push es

    mov [ata_buf], bx
    mov [ata_buf_seg], es
    mov [ata_lba], cx
    mov [ata_lba+2], dx

    call ata_wait_ready
    jc .error

    mov al, 0xE0
    mov dx, ATA_DRIVE
    out dx, al

    call ata_wait_ready
    jc .error

    mov dx, ATA_SECCOUNT
    mov al, 1
    out dx, al

    mov ax, [ata_lba]
    mov dx, ATA_LBA_LO
    out dx, al
    mov al, ah
    mov dx, ATA_LBA_MID
    out dx, al

    mov ax, [ata_lba+2]
    mov dx, ATA_LBA_HI
    out dx, al

    mov al, ah
    and al, 0x0F
    or al, 0xE0
    mov dx, ATA_DRIVE
    out dx, al

    mov dx, ATA_CMD
    mov al, ATA_CMD_READ
    out dx, al

    call ata_wait_drq
    jc .error

    mov di, [ata_buf]
    mov ax, [ata_buf_seg]
    mov es, ax
    mov dx, ATA_DATA
    mov cx, 256
    rep insw

    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.error:
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

ata_write:
    push ax
    push bx
    push cx
    push dx
    push si
    push ds

    mov [ata_buf], bx
    mov [ata_buf_seg], es
    mov [ata_lba], cx
    mov [ata_lba+2], dx

    call ata_wait_ready
    jc .error

    mov al, 0xE0
    mov dx, ATA_DRIVE
    out dx, al

    call ata_wait_ready
    jc .error

    mov dx, ATA_SECCOUNT
    mov al, 1
    out dx, al

    mov ax, [ata_lba]
    mov dx, ATA_LBA_LO
    out dx, al
    mov al, ah
    mov dx, ATA_LBA_MID
    out dx, al

    mov ax, [ata_lba+2]
    mov dx, ATA_LBA_HI
    out dx, al

    mov al, ah
    and al, 0x0F
    or al, 0xE0
    mov dx, ATA_DRIVE
    out dx, al

    mov dx, ATA_CMD
    mov al, ATA_CMD_WRITE
    out dx, al

    call ata_wait_drq
    jc .error

    mov si, [ata_buf]
    mov ax, [ata_buf_seg]
    mov ds, ax
    mov dx, ATA_DATA
    mov cx, 256
    rep outsw

    call ata_wait_ready
    jc .error

    pop ds
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.error:
    pop ds
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

ata_wait_ready:
    push ax
    push cx
    push dx
    mov cx, 0xFFFF
.loop:
    mov dx, ATA_STATUS
    in al, dx
    test al, 0x80
    jz .ready
    loop .loop
    pop dx
    pop cx
    pop ax
    stc
    ret
.ready:
    pop dx
    pop cx
    pop ax
    clc
    ret

ata_wait_drq:
    push ax
    push cx
    push dx
    mov cx, 0xFFFF
.loop:
    mov dx, ATA_STATUS
    in al, dx
    test al, 0x80
    jnz .next
    test al, 0x08
    jnz .ready
.next:
    dec cx
    jnz .loop
    pop dx
    pop cx
    pop ax
    stc
    ret
.ready:
    pop dx
    pop cx
    pop ax
    clc
    ret
