; ===============================================================
; NetDOS Bootloader
;
;   Target  : 8086/8088 Real Mode, BITS 16
;   Purpose : Probe memory, load KERNEL.SYS from disk, then jump
;             to the kernel entry point.
;
; Update History
;   * v1.1  Memory probe now increments 1KB at a time and updates
;           the screen after each successful test, mimicking the
;           POST memory count of early PCs.
; ===============================================================

BITS 16
ORG 0x7C00

; ===============================================================
; Constants
; ===============================================================
SEG_KERNEL  equ 0x0900
SEG_KSTACK  equ 0x0B80

; ===============================================================
; Entry point
; ===============================================================
boot_entry:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti

    ; Save boot drive number supplied by BIOS in DL
    mov [boot_drive], dl

    ; Switch to 80x25 color text mode and clear the screen
    mov ax, 0x0003
    int 0x10

    ; Print the banner
    mov si, msg_banner
    call print_str
    call print_crlf

    ; Detect usable conventional memory size
    ; (the probe routine itself updates the screen)
    call probe_memory

    ; Load the kernel image from disk
    call load_kernel

    ; Pass memory size in AX and boot drive in DL to the kernel
    mov ax, [mem_top_kb]
    mov dl, [boot_drive]

    ; Set DS and ES to the kernel segment
    mov cx, SEG_KERNEL
    mov ds, cx
    mov es, cx

    ; Set up kernel stack: SS=0B80, SP=0800
    mov cx, SEG_KSTACK
    mov ss, cx
    mov sp, 0x0800

    ; Jump to kernel entry at 0900:0000
    jmp SEG_KERNEL:0x0000

; ===============================================================
; Clear screen via BIOS video service
; ===============================================================
clear_screen:
    push ax
    mov ax, 0x0003
    int 0x10
    pop ax
    ret

; ===============================================================
; Print the character in AL using BIOS teletype output
; ===============================================================
print_char:
    push ax
    push bx
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    pop bx
    pop ax
    ret

; ===============================================================
; Print NUL terminated string at DS:SI
; ===============================================================
print_str:
    push ax
    push si
.loop:
    lodsb
    test al, al
    jz .done
    call print_char
    jmp .loop
.done:
    pop si
    pop ax
    ret

; ===============================================================
; Print CR + LF
; ===============================================================
print_crlf:
    push ax
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    pop ax
    ret

; ===============================================================
; Print unsigned decimal value in AX
; ===============================================================
print_dec:
    push ax
    push bx
    push cx
    push dx
    mov bx, 10
    xor cx, cx
    xor dx, dx
.div_loop:
    xor dx, dx
    div bx
    push dx
    inc cx
    test ax, ax
    jnz .div_loop
.print_loop:
    pop dx
    mov al, dl
    add al, '0'
    call print_char
    loop .print_loop
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ===============================================================
; Probe conventional memory size
;
;   Tests candidates 64, 65, ..., 640 KB. For each candidate N,
;   writes 0xAA to physical address (N*1024)-1, reads it back,
;   and compares. The highest candidate that matches is stored
;   into mem_top_kb. The original byte is always restored.
;
;   After each successful test the current value is printed
;   on the screen, so the visible count rises one KB at a time.
; ===============================================================
probe_memory:
    push ax
    push bx
    push cx
    push dx
    push di
    push es
    push si

    mov word [mem_top_kb], 0
    mov cx, 64
.probe_loop:
    ; Physical addr = CX*1024 - 1
    ;   => seg = CX*64 - 1, off = 15
    mov ax, cx
    shl ax, 6              ; AX = CX * 64
    dec ax                 ; AX = CX * 64 - 1
    mov es, ax
    mov di, 15             ; phys = AX*16 + 15 = CX*1024 - 1

    ; Save the original byte
    mov al, [es:di]
    mov bl, al

    ; Write marker, then read it back
    mov byte [es:di], 0xAA
    mov al, [es:di]
    cmp al, 0xAA

    ; Restore the original byte
    mov [es:di], bl

    ; Stop at the first failed probe
    je .probe_ok
    jmp .probe_done
.probe_ok:
    mov [mem_top_kb], cx

    push cx
    mov si, msg_ram_prefix
    call print_str
    mov ax, cx
    call print_dec
    mov si, msg_ram_suffix
    call print_str
    mov al, 13
    call print_char
    pop cx
 
    inc cx
    cmp cx, 640
    jbe .probe_loop

.probe_done:
    call print_crlf
    pop si
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ===============================================================
; Load KERNEL.SYS from disk into SEG_KERNEL:0000
;
;   Uses BIOS INT 13h AH=02h (CHS read) on floppy geometry
;   (head 0, track 0). Reads 16 sectors total (8 KB):
;     * sectors 2-9   -> 0900:0000
;     * sectors 10-17 -> 0900:1000
;   Halts on any disk error.
; ===============================================================
load_kernel:
    push ax
    push bx
    push cx
    push dx
    push es

    mov ax, SEG_KERNEL
    mov es, ax

    ; First chunk: sectors 2-9 -> 0900:0000
    mov bx, 0x0000
    mov ah, 0x02
    mov al, 8
    mov ch, 0
    mov cl, 2
    mov dh, 0
    mov dl, [boot_drive]
    int 0x13
    jc .disk_error

    ; Second chunk: sectors 10-17 -> 0900:1000
    mov bx, 0x1000
    mov ah, 0x02
    mov al, 8
    mov ch, 0
    mov cl, 10
    mov dh, 0
    mov dl, [boot_drive]
    int 0x13
    jc .disk_error

    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    ret

.disk_error:
    mov si, msg_disk_error
    call print_str
    cli
    hlt
    jmp .disk_error

; ===============================================================
; Data
; ===============================================================
boot_drive:     db 0
mem_top_kb:     dw 0

msg_banner:     db 'NetDOS BOOTLOADER v1.1', 0
msg_ram_prefix: db '0 - ', 0
msg_ram_suffix: db 'KB', 0
msg_disk_error: db 'DISK ERROR!', 0

; ===============================================================
; Pad to 510 bytes and append the boot signature
; ===============================================================
times 510 - ($ - $$) db 0
dw 0xAA55
