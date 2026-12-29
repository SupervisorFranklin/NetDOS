; =============================================================================
; KERNEL.ASM - NetDOS Kernel  (r0.9: §3.1-3.17 fixes + BSOD + IRQ0 fix)
; =============================================================================
; Changes vs r0.8:
;   - §2.1 orig_int08 moved from .data to .text (CS-relative)
;   - §2.2 kernel_irq0 jmp far [cs:orig_int08] now resolves correctly
;   - §2.3 k_panic / print_hex_byte replaced with Windows 8+ style BSOD
;   - §2.4 BSOD strings appended to .data
;   - r0.9.1: IRQ0 chaining via INT 0x81 trampoline (drop CS-relative far ptr)
;   - r0.9.1: rename .sys_file_delete .release to avoid NASM local label clash
; =============================================================================

BITS 16
ORG 0

; ---- constants ----
SEG_KERNEL      equ 0x0900
SEG_KDATA       equ 0x0B00
SEG_KSTACK      equ 0x0B80
SEG_DISKBUF     equ 0x0C00
SEG_CMD         equ 0x0F00
SEG_USER        equ 0x1000

SYS_KBD_READ    equ 0x01
SYS_SCR_CHAR    equ 0x02
SYS_SCR_STRING  equ 0x09
SYS_CMD_READLINE equ 0x0A
SYS_FILE_OPEN   equ 0x30
SYS_FILE_READ   equ 0x31
SYS_FILE_WRITE  equ 0x32
SYS_FILE_DELETE equ 0x33
SYS_DIR_ENUM    equ 0x34
SYS_PROG_EXEC   equ 0x40
SYS_PROG_EXIT   equ 0x4C
SYS_ALLOC_MEM   equ 0x48
SYS_FREE_MEM    equ 0x49
SYS_RESIZE_MEM  equ 0x4A

ERR_INVALID_FUNC    equ 0x01
ERR_FILE_NOT_FOUND  equ 0x02
ERR_PATH_NOT_FOUND  equ 0x03
ERR_NO_HANDLES      equ 0x04
ERR_ACCESS_DENIED   equ 0x05
ERR_INVALID_HANDLE  equ 0x06
ERR_NO_MEM          equ 0x07
ERR_NO_SPACE        equ 0x08
ERR_BAD_FORMAT      equ 0x09
ERR_FILE_TOO_BIG    equ 0x0A
ERR_DISK_IO         equ 0x0B
ERR_NOT_COM         equ 0x0C
ERR_INVALID_PARAM   equ 0x0D

FS_SUPER_LBA    equ 25
FS_FAT_LBA      equ 26
FS_ROOT_LBA     equ 27
FS_DATA_LBA     equ 31
FS_MAX_FILES    equ 64
FS_MAX_CLUSTERS equ 256

BSOD_ATTR       equ 0x1F
BSOD_VIDEO      equ 0xB800
BSOD_ERR_OFF    equ 14


section .text

kernel_entry:
    cli
    push ax
    push dx

    push cs
    pop ds
    mov si, data_phys
    mov ax, SEG_KDATA
    mov es, ax
    xor di, di
    mov cx, DATA_SIZE
    rep movsb

    mov ax, SEG_KDATA
    mov ds, ax
    mov es, ax

    pop dx
    pop ax
    mov [g_sys_mem_kb], ax
    mov [g_boot_drive], dl
    mov [g_current_drive], dl

    call k_init_screen
    call k_init_keyboard
    call k_init_timer
    call k_init_disk
    call k_setup_memory
    call k_install_exceptions
    call k_mount_netfs
    call k_load_cmd

    mov ax, SEG_CMD
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFFE
    sti
    jmp SEG_CMD:0x0000

k_setup_memory:
    ret

setup_program_mcb:
    push ax
    push bx
    push di
    push es

    mov ax, [fs_cur_size]
    add ax, 15
    shr ax, 4
    add ax, SEG_USER + 16

    mov bx, [g_sys_mem_kb]
    shl bx, 6
    sub bx, ax

    mov es, ax
    xor di, di
    mov byte [es:di+0], 'Z'
    mov word [es:di+1], 0
    mov word [es:di+3], bx

    pop es
    pop di
    pop bx
    pop ax
    ret

k_init_keyboard:
    ret

k_init_screen:
    call io_scr_clear
    ret

k_init_timer:
    push ax
    push es

    xor ax, ax
    mov es, ax

    mov ax, [es:0x08*4]
    mov [es:0x81*4], ax
    mov ax, [es:0x08*4+2]
    mov [es:0x81*4+2], ax

    mov word [es:0x08*4], kernel_irq0
    mov word [es:0x08*4+2], SEG_KERNEL

    call io_timer_init

    pop es
    pop ax
    ret

kernel_irq0:
    push ds
    push ax

    mov ax, SEG_KDATA
    mov ds, ax

    add word [g_timer_ticks], 1
    adc word [g_timer_ticks+2], 0

    pop ax
    pop ds

    int 0x81
    iret

k_load_cmd:
    push ax
    push bx
    push cx
    push dx
    push si
    push es

    mov ax, SEG_CMD
    mov es, ax
    mov bx, 0x0000

    mov cx, 17
    mov si, 8
.read_loop:
    push cx
    push si
    xor dx, dx
    call ata_read
    pop si
    pop cx
    jc .error
    add bx, 512
    inc cx
    dec si
    jnz .read_loop

    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

.error:
    mov si, msg_disk_err
    call io_scr_puts
    cli
.halt:
    hlt
    jmp .halt

prog_load_com:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es

    push ds
    pop es
    call fs_find_file
    jc .not_found

    cmp word [fs_cur_size], 0xFE00
    ja .too_big

    mov ax, SEG_USER
    mov bx, [fs_cur_size]
    add bx, 256
    mov cx, [g_sys_mem_kb]
    shl cx, 6
    sub cx, SEG_USER
    shl cx, 4
    cmp bx, cx
    ja .no_mem

    call build_psp
    call fs_read_to_user
    jc .read_error

    call setup_program_mcb

    mov [g_current_psp], SEG_USER

    mov cx, [fs_cur_size]

    mov ax, SEG_USER
    mov ss, ax
    mov sp, 0xFFFE
    xor ax, ax
    mov [ss:0xFFFE], ax

    mov ax, SEG_USER
    mov ds, ax
    mov es, ax

    mov ax, 0
    mov bx, 0
    mov dx, 0
    mov si, 0x0081
    mov di, 0x0080
    mov bp, 0

    jmp SEG_USER:0x0100

.not_found:
    mov ah, ERR_FILE_NOT_FOUND
    jmp .fail
.too_big:
    mov ah, ERR_FILE_TOO_BIG
    jmp .fail
.no_mem:
    mov ah, ERR_NO_MEM
    jmp .fail
.read_error:
    mov ah, ERR_DISK_IO
    jmp .fail

.fail:
    pop es
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

build_psp:
    push ax
    push cx
    push di
    push es

    mov ax, SEG_USER
    mov es, ax
    xor di, di
    mov cx, 256
    xor al, al
    rep stosb

    mov byte [es:0x0000], 0xCD
    mov byte [es:0x0001], 0x20

    mov ax, [g_sys_mem_kb]
    shl ax, 6
    mov [es:0x0002], ax

    mov byte [es:0x003E], 1
    mov byte [es:0x003F], 0

    mov byte [es:0x0040], 0xCD
    mov byte [es:0x0041], 0x21

    mov byte [es:0x0080], 0
    mov byte [es:0x0081], 13

    pop es
    pop di
    pop cx
    pop ax
    ret

prog_terminate:
    push ds
    push ax

    mov [g_last_exit_code], al

    xor ax, ax
    mov ds, ax
    mov word [ds:0x22*4], 0
    mov word [ds:0x22*4+2], 0
    mov word [ds:0x23*4], 0
    mov word [ds:0x23*4+2], 0
    mov word [ds:0x24*4], 0
    mov word [ds:0x24*4+2], 0

    pop ax
    pop ds

    push ds
    push ax
    mov ax, SEG_KDATA
    mov ds, ax
    call setup_program_mcb
    pop ax
    pop ds

    mov ax, SEG_CMD
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFFE
    sti
    jmp SEG_CMD:0x0000

fs_find_file:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es

    mov si, dx

    mov ax, SEG_DISKBUF
    mov es, ax

    mov cx, FS_ROOT_LBA
    mov bx, 0x0000
    mov di, 4
.read_root:
    push cx
    xor dx, dx
    call ata_read
    pop cx
    jc .not_found
    add bx, 512
    inc cx
    dec di
    jnz .read_root

    xor bx, bx
.entry_loop:
    cmp bx, 2048
    jae .not_found
    mov al, [es:bx]
    cmp al, 0
    je .skip_entry
    cmp al, 0xFF
    je .skip_entry

    push bx
    push si
    mov di, bx
    mov cx, 24
.cmp_loop:
    mov al, [si]
    mov ah, [es:di]

    cmp al, 'a'
    jb .al_ok
    cmp al, 'z'
    ja .al_ok
    sub al, 32
.al_ok:
    cmp ah, 'a'
    jb .ah_ok
    cmp ah, 'z'
    ja .ah_ok
    sub ah, 32
.ah_ok:

    cmp al, ah
    jne .next_entry
    test al, al
    jz .found
    inc si
    inc di
    loop .cmp_loop
    jmp .next_entry

.found:
    pop si
    pop bx
    mov [fs_cur_entry], bx
    mov ax, [es:bx+24]
    add ax, FS_DATA_LBA
    mov [fs_cur_lba], ax
    mov word [fs_cur_lba+2], 0
    mov ax, [es:bx+26]
    mov [fs_cur_size], ax

    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.next_entry:
    pop si
    pop bx
.skip_entry:
    add bx, 32
    jmp .entry_loop

.not_found:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

fs_read_to_user:
    push ax
    push bx
    push cx
    push dx
    push si
    push es

    mov ax, SEG_USER
    mov es, ax
    mov bx, 0x0100

    mov cx, [fs_cur_lba]

    mov ax, [fs_cur_size]
    test ax, ax
    jz .zero
    dec ax
    shr ax, 9
    inc ax
    jmp .got
.zero:
    mov ax, 1
.got:
    mov si, ax

.read_loop:
    push cx
    push si
    xor dx, dx
    call ata_read
    pop si
    pop cx
    jc .error

    add bx, 512
    inc cx
    dec si
    jnz .read_loop

    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.error:
    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

fs_alloc_clusters:
    push bx
    push cx
    push dx
    push si
    push di

    mov dx, ax
    test dx, dx
    jnz .start
    mov dx, 1
.start:
    xor bx, bx

.try:
    mov ax, bx
    add ax, dx
    cmp ax, FS_MAX_CLUSTERS
    ja .full

    mov cx, dx
    mov si, bx
.check:
    push ax
    mov ax, si
    shl ax, 1
    mov di, ax
    pop ax
    cmp word [fat_cache + di], 0
    jne .not_free
    inc si
    loop .check

    mov cx, dx
    mov si, bx
.mark:
    push ax
    mov ax, si
    shl ax, 1
    mov di, ax
    pop ax
    mov word [fat_cache + di], 0xFFFF
    inc si
    loop .mark

    mov ax, bx
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    clc
    ret

.not_free:
    inc bx
    jmp .try

.full:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    stc
    ret

fs_alloc_dir_entry:
    push ax
    push bx
    push cx
    push dx
    push si
    push es

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_ROOT_LBA
    mov si, 4
.rd:
    push cx
    push si
    xor dx, dx
    call ata_read
    pop si
    pop cx
    jc .error
    add bx, 512
    inc cx
    dec si
    jnz .rd

    xor bx, bx
.scan:
    mov al, [es:bx]
    cmp al, 0
    je .found
    cmp al, 0xFF
    je .found
    add bx, 32
    cmp bx, 2048
    jb .scan
    jmp .error

.found:
    mov [fs_cur_entry], bx
    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.error:
    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

fs_fill_dir_entry:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push es

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_ROOT_LBA
    mov bp, 4
.rd:
    push cx
    push bp
    xor dx, dx
    call ata_read
    pop bp
    pop cx
    jc .error
    add bx, 512
    inc cx
    dec bp
    jnz .rd

    mov di, [fs_cur_entry]
    mov cx, 32
    xor al, al
    rep stosb

    mov si, filename_buf
    mov di, [fs_cur_entry]
    mov cx, 24
.name:
    lodsb
    test al, al
    jz .name_done
    stosb
    loop .name
.name_done:

    mov bx, [fs_cur_entry]
    mov ax, [fs_new_cluster]
    mov [es:bx+24], ax

    mov ax, [saved_write_size]
    mov [es:bx+26], ax
    mov word [es:bx+28], 0

    xor bx, bx
    mov cx, FS_ROOT_LBA
    mov bp, 4
.wr:
    push cx
    push bp
    xor dx, dx
    call ata_write
    pop bp
    pop cx
    jc .error
    add bx, 512
    inc cx
    dec bp
    jnz .wr

    pop es
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.error:
    pop es
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

fs_write_fat:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es
    push ds

    mov ax, SEG_DISKBUF
    mov es, ax
    push cs
    pop ds
    mov si, fat_cache
    xor di, di
    mov cx, 256
    rep movsw

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_FAT_LBA
    xor dx, dx
    call ata_write
    jc .error

    pop ds
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.error:
    pop ds
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

k_mount_netfs:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_SUPER_LBA
    xor dx, dx
    call ata_read
    jc .error

    cmp byte [es:0], 'N'
    jne .error
    cmp byte [es:1], 'E'
    jne .error
    cmp byte [es:2], 'T'
    jne .error
    cmp byte [es:3], 'F'
    jne .error
    cmp byte [es:4], 'S'
    jne .error

    mov ax, [es:7]
    mov [g_fs_root_lba], ax
    mov ax, [es:13]
    mov [g_fs_data_lba], ax

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_FAT_LBA
    xor dx, dx
    call ata_read
    jc .error

    push ds
    mov ax, SEG_DISKBUF
    mov ds, ax
    xor si, si
    push cs
    pop es
    mov di, fat_cache
    mov cx, 256
    rep movsw
    pop ds

    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

.error:
    mov si, msg_fs_err
    call io_scr_puts
    cli
.halt:
    hlt
    jmp .halt

k_init_disk:
    ret

k_disk_read:
    push ax
    cmp al, 0x80
    jae .ata
    pop ax
    stc
    ret
.ata:
    pop ax
    jmp ata_read

k_install_exceptions:
    push ax
    push es
    xor ax, ax
    mov es, ax

    mov word [es:0x00], exc_div0
    mov word [es:0x02], SEG_KERNEL

    mov word [es:0x10], exc_overflow
    mov word [es:0x12], SEG_KERNEL

    mov word [es:0x18], exc_illinst
    mov word [es:0x1A], SEG_KERNEL

    mov word [es:0x80], prog_terminate
    mov word [es:0x82], SEG_KERNEL

    mov word [es:0x84], kernel_int21
    mov word [es:0x86], SEG_KERNEL

    pop es
    pop ax
    ret

exc_div0:
    mov ax, 0
    jmp k_panic
exc_overflow:
    mov ax, 4
    jmp k_panic
exc_illinst:
    mov ax, 6
    jmp k_panic

k_panic:
    cli
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push ds
    push es

    mov bp, sp

    mov ax, SEG_KDATA
    mov ds, ax

    call bsod_clear

    mov bx, 3*80 + 1
    mov si, bsod_emoji
    call bsod_puts

    mov bx, 3*80 + 10
    mov si, bsod_title
    call bsod_puts

    mov bx, 5*80
    mov si, bsod_line1
    call bsod_puts
    mov bx, 6*80
    mov si, bsod_line2
    call bsod_puts

    mov bx, 10*80
    mov si, bsod_code_prefix
    call bsod_puts

    mov bx, 10*80 + 11
    mov ax, [bp + BSOD_ERR_OFF]
    call bsod_put_hex32

    mov bx, 11*80
    mov si, bsod_exc_prefix
    call bsod_puts

    mov bx, 11*80 + 11
    mov ax, [bp + BSOD_ERR_OFF]
    call bsod_exc_name

    mov bx, 20*80 + 28
    mov si, bsod_hint
    call bsod_puts

.halt:
    hlt
    jmp .halt

bsod_clear:
    push ax
    push cx
    push di
    push es
    mov ax, BSOD_VIDEO
    mov es, ax
    xor di, di
    mov ax, (BSOD_ATTR << 8) | 0x20
    mov cx, 2000
    rep stosw
    pop es
    pop di
    pop cx
    pop ax
    ret

bsod_puts:
    push ax
    push di
    push es
    mov ax, BSOD_VIDEO
    mov es, ax
    mov di, bx
    shl di, 1
    mov ah, BSOD_ATTR
.loop:
    lodsb
    test al, al
    jz .done
    mov [es:di], al
    mov [es:di+1], ah
    add di, 2
    jmp .loop
.done:
    pop es
    pop di
    pop ax
    ret

bsod_put_hex32:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    mov bp, sp

    mov ax, BSOD_VIDEO
    mov es, ax
    mov di, bx
    shl di, 1
    mov cl, BSOD_ATTR

    mov byte [es:di], '0'
    mov [es:di+1], cl
    add di, 2
    mov byte [es:di], 'x'
    mov [es:di+1], cl
    add di, 2

    mov si, [bp+16]

    mov bh, 4
.zero:
    mov byte [es:di], '0'
    mov [es:di+1], cl
    add di, 2
    dec bh
    jnz .zero

    mov ax, si
    mov bh, 4
.hex:
    rol ax, 4
    mov bl, al
    and bl, 0x0F
    cmp bl, 10
    jb .digit
    add bl, 'A' - 10
    jmp .store
.digit:
    add bl, '0'
.store:
    mov [es:di], bl
    mov [es:di+1], cl
    add di, 2
    dec bh
    jnz .hex

    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

bsod_exc_name:
    push ax
    push si

    cmp ax, 0
    je .div0
    cmp ax, 4
    je .ovf
    cmp ax, 6
    je .inv
    jmp .unk

.div0:
    mov si, bsod_name_div0
    jmp .print
.ovf:
    mov si, bsod_name_ovf
    jmp .print
.inv:
    mov si, bsod_name_inv
    jmp .print
.unk:
    mov si, bsod_name_unknown
.print:
    call bsod_puts

    pop si
    pop ax
    ret

kernel_int21:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es

    mov ax, ds
    push ax
    mov ax, SEG_KDATA
    mov ds, ax
    pop word [saved_user_ds]

    cmp ah, 0x01
    je .sys_kbd_read
    cmp ah, 0x02
    je .sys_scr_char
    cmp ah, 0x09
    je .sys_scr_string
    cmp ah, 0x0A
    je .sys_readline
    cmp ah, 0x30
    je .sys_file_open
    cmp ah, 0x31
    je .sys_file_read
    cmp ah, 0x32
    je .sys_file_write
    cmp ah, 0x33
    je .sys_file_delete
    cmp ah, 0x34
    je .sys_dir_enum
    cmp ah, 0x40
    je .sys_prog_exec
    cmp ah, 0x48
    je .sys_alloc_mem
    cmp ah, 0x49
    je .sys_free_mem
    cmp ah, 0x4C
    je .sys_prog_exit

    mov ah, ERR_INVALID_FUNC
    jmp .fail

.sys_kbd_read:
    call io_kbd_read
    jmp .done_keep_ax_cx

.sys_scr_char:
    call io_scr_putc
    jmp .done

.sys_scr_string:
    push ds
    mov ax, [saved_user_ds]
    mov ds, ax
    mov si, dx
    call io_scr_puts
    pop ds
    jmp .done

.sys_readline:
    push ds
    mov ax, [saved_user_ds]
    mov ds, ax
    call k_readline
    pop ds
    jmp .done

.sys_file_open:
    call k_copy_username
    mov dx, filename_buf
    call fs_find_file
    jc .fail_file_not_found
    mov cx, [fs_cur_size]
    jmp .done_keep_cx

.sys_file_read:
    mov [saved_buf_off], bx
    mov [saved_buf_seg], es

    call k_copy_username
    mov dx, filename_buf
    call fs_find_file
    jc .fail_file_not_found

    mov ax, [saved_buf_seg]
    mov es, ax
    mov bx, [saved_buf_off]

    mov ax, [fs_cur_size]
    test ax, ax
    jz .rd_zero
    dec ax
    shr ax, 9
    inc ax
    jmp .rd_sectors
.rd_zero:
    mov ax, 1
.rd_sectors:
    mov si, ax

    mov cx, [fs_cur_lba]

.read_loop:
    push cx
    push si
    push bx
    push es
    xor dx, dx
    call ata_read
    pop es
    pop bx
    pop si
    pop cx
    jc .fail_disk

    add bx, 512
    inc cx
    dec si
    jnz .read_loop

    mov cx, [fs_cur_size]
    jmp .done_keep_ax_cx

.sys_file_write:
    mov [saved_write_size], cx
    mov [saved_buf_off], bx
    mov [saved_buf_seg], es

    mov ax, cx
    cmp ax, 0xFE00
    ja .fail_file_too_big

    call k_copy_username

    mov dx, filename_buf
    call fs_find_file
    jnc .found_existing

    call fs_alloc_dir_entry
    jc .fail_no_space

    mov ax, [saved_write_size]
    test ax, ax
    jz .nf_zero
    dec ax
    shr ax, 9
    inc ax
    jmp .nf_alloc
.nf_zero:
    mov ax, 1
.nf_alloc:
    call fs_alloc_clusters
    jc .fail_no_space

    mov [fs_new_cluster], ax
    add ax, FS_DATA_LBA
    mov [fs_cur_lba], ax
    mov word [fs_cur_lba+2], 0

    call fs_fill_dir_entry
    jc .fail_disk
    call fs_write_fat
    jc .fail_disk
    jmp .do_write

.found_existing:
    mov ax, [saved_write_size]
    cmp ax, [fs_cur_size]
    jbe .do_write

    mov ax, [saved_write_size]
    test ax, ax
    jz .grow_zero
    dec ax
    shr ax, 9
    inc ax
    jmp .grow_count
.grow_zero:
    mov ax, 1
.grow_count:
    push ax

    mov cx, [fs_cur_size]
    test cx, cx
    jz .old_zero
    dec cx
    shr cx, 9
    inc cx
    jmp .old_count
.old_zero:
    mov cx, 1
.old_count:
    mov ax, [fs_cur_lba]
    sub ax, FS_DATA_LBA
    mov di, ax
.release:
    mov si, di
    shl si, 1
    mov word [fat_cache + si], 0
    inc di
    loop .release

    pop ax
    call fs_alloc_clusters
    jc .fail_no_space

    mov [fs_new_cluster], ax
    add ax, FS_DATA_LBA
    mov [fs_cur_lba], ax
    mov word [fs_cur_lba+2], 0

    call fs_fill_dir_entry
    jc .fail_disk
    call fs_write_fat
    jc .fail_disk

.do_write:
    mov ax, [saved_buf_seg]
    mov es, ax
    mov bx, [saved_buf_off]

    mov ax, [saved_write_size]
    test ax, ax
    jz .dw_zero
    dec ax
    shr ax, 9
    inc ax
    jmp .dw_sectors
.dw_zero:
    mov ax, 1
.dw_sectors:
    mov si, ax
    mov cx, [fs_cur_lba]

.wloop:
    push cx
    push si
    push bx
    push es
    xor dx, dx
    call ata_write
    pop es
    pop bx
    pop si
    pop cx
    jc .fail_disk

    add bx, 512
    inc cx
    dec si
    jnz .wloop

    call k_update_dir_size
    jmp .done

.fail_file_too_big:
    mov ah, ERR_FILE_TOO_BIG
    jmp .fail
.fail_no_space:
    mov ah, ERR_NO_SPACE
    jmp .fail

.sys_file_delete:
    call k_copy_username
    mov dx, filename_buf
    call fs_find_file
    jc .fail_file_not_found

    mov ax, [fs_cur_lba]
    sub ax, FS_DATA_LBA
    mov di, ax

    mov ax, [fs_cur_size]
    test ax, ax
    jz .del_zero
    dec ax
    shr ax, 9
    inc ax
    jmp .del_count
.del_zero:
    mov ax, 1
.del_count:
    mov cx, ax

.del_release:
    mov si, di
    shl si, 1
    mov word [fat_cache + si], 0
    inc di
    loop .del_release

    call fs_write_fat
    jc .fail_disk

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_ROOT_LBA
    mov si, 4
.sd_rd:
    push cx
    push si
    xor dx, dx
    call ata_read
    pop si
    pop cx
    jc .fail_disk
    add bx, 512
    inc cx
    dec si
    jnz .sd_rd

    mov bx, [fs_cur_entry]
    mov byte [es:bx], 0xFF

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_ROOT_LBA
    mov si, 4
.sd_wr:
    push cx
    push si
    xor dx, dx
    call ata_write
    pop si
    pop cx
    jc .fail_disk
    add bx, 512
    inc cx
    dec si
    jnz .sd_wr

    jmp .done

.sys_prog_exec:
    call prog_load_com
    jc .fail
    mov al, [g_last_exit_code]
    jmp .done_keep_ax_cx

.sys_prog_exit:
    call prog_terminate
    jmp .done

.sys_dir_enum:
    call k_dir_enum
    jc .fail_file_not_found
    jmp .done_keep_dir

.sys_alloc_mem:
    test bx, bx
    jz .fail_invalid_param
    push bx
    push cx
    push si
    push di

    mov ax, SEG_USER
    mov es, ax
    xor di, di

.scan:
    mov al, [es:di]
    cmp al, 'M'
    je .chk
    cmp al, 'Z'
    je .chk
    jmp .no_mem
.chk:
    cmp word [es:di+1], 0
    jne .next
    cmp word [es:di+3], bx
    jb .next

    mov ax, di
    add ax, 16
    shr ax, 4
    add ax, SEG_USER
    push ax

    mov cx, [es:di+3]
    sub cx, bx

    mov word [es:di+1], 0xFFFF
    mov word [es:di+3], bx

    test cx, cx
    jz .no_split

    mov byte [es:di+0], 'M'

    mov ax, bx
    shl ax, 4
    add ax, 16
    add di, ax

    mov byte [es:di+0], 'Z'
    mov word [es:di+1], 0
    mov word [es:di+3], cx

.no_split:
    pop ax
    pop di
    pop si
    pop cx
    pop bx
    jmp .done

.next:
    mov ax, [es:di+3]
    shl ax, 4
    add ax, 16
    add di, ax
    jmp .scan

.no_mem:
    mov ah, ERR_NO_MEM
    pop di
    pop si
    pop cx
    pop bx
    jmp .fail

.fail_invalid_param:
    mov ah, ERR_INVALID_PARAM
    jmp .fail

.sys_free_mem:
    push ax
    push bx
    push di
    mov ax, es
    dec ax
    mov es, ax
    xor di, di
    mov word [es:di+1], 0
    pop di
    pop bx
    pop ax
    jmp .done

.fail_file_not_found:
    mov ah, ERR_FILE_NOT_FOUND
    jmp .fail
.fail_disk:
    mov ah, ERR_DISK_IO
    jmp .fail

.fail:
    pop es
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    add sp, 2
    stc
    iret

.done:
    pop es
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    iret

.done_keep_ax_cx:
    pop es
    pop ds
    pop di
    pop si
    pop dx
    add sp, 2
    pop bx
    add sp, 2
    clc
    iret

.done_keep_cx:
    pop es
    pop ds
    pop di
    pop si
    pop dx
    add sp, 2
    pop bx
    add sp, 2
    clc
    iret

.done_keep_dir:
    add sp, 2
    pop ds
    pop di
    add sp, 2
    pop dx
    pop cx
    pop bx
    add sp, 2
    clc
    iret

k_copy_username:
    push ax
    push cx
    push si
    push di
    push es

    mov ax, [saved_user_ds]
    mov es, ax
    mov si, dx
    mov di, filename_buf
    mov cx, 24
.copy:
    mov al, [es:si]
    mov [di], al
    test al, al
    jz .done
    inc si
    inc di
    loop .copy
    mov byte [di], 0
.done:
    pop es
    pop di
    pop si
    pop cx
    pop ax
    ret

k_update_dir_size:
    push ax
    push bx
    push cx
    push dx
    push si
    push es

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_ROOT_LBA
    mov si, 4
.rd:
    push cx
    push si
    xor dx, dx
    call ata_read
    pop si
    pop cx
    jc .error
    add bx, 512
    inc cx
    dec si
    jnz .rd

    mov bx, [fs_cur_entry]
    mov ax, [saved_write_size]
    mov [es:bx+26], ax

    mov ax, SEG_DISKBUF
    mov es, ax
    xor bx, bx
    mov cx, FS_ROOT_LBA
    mov si, 4
.wr:
    push cx
    push si
    xor dx, dx
    call ata_write
    pop si
    pop cx
    jc .error
    add bx, 512
    inc cx
    dec si
    jnz .wr

    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret
.error:
    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

k_readline:
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    mov di, dx
    mov cl, al
    xor ch, ch
    mov si, di
    inc di
    xor bx, bx

.read_loop:
    call io_kbd_read
    cmp al, 13
    je .done
    cmp al, 8
    je .backspace
    cmp bx, cx
    jae .read_loop

    call io_scr_putc
    stosb
    inc bx
    jmp .read_loop

.backspace:
    test bx, bx
    jz .read_loop
    dec di
    dec bx
    mov al, 8
    call io_scr_putc
    mov al, ' '
    call io_scr_putc
    mov al, 8
    call io_scr_putc
    jmp .read_loop

.done:
    mov [si], bl
    mov byte [di], 13
    mov al, 13
    call io_scr_putc
    mov al, 10
    call io_scr_putc

    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

k_dir_enum:
    push ax
    push bx
    push cx
    push dx
    push di

    cmp bx, FS_MAX_FILES
    jae .error

    mov ax, SEG_DISKBUF
    mov es, ax

    mov di, bx

    mov cx, FS_ROOT_LBA
    xor bx, bx
    mov si, 4
.read_loop:
    push cx
    push si
    xor dx, dx
    call ata_read
    pop si
    pop cx
    jc .error
    add bx, 512
    inc cx
    dec si
    jnz .read_loop

    xor si, si
    xor cx, cx
.scan:
    cmp si, 2048
    jae .error
    mov al, [es:si]
    cmp al, 0
    je .skip
    cmp al, 0xFF
    je .skip
    cmp cx, di
    je .found
    inc cx
.skip:
    add si, 32
    jmp .scan

.found:
    mov ax, [es:si+26]
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.error:
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

%include "IO.ASM"

; =============================================================================
; DATA SECTION (vstart=0, copied to SEG_KDATA at boot)
; =============================================================================
data_phys:

section .data vstart=0

g_sys_mem_kb:       dw 640
g_boot_drive:       db 0
g_current_drive:    db 0
g_timer_ticks:      dd 0
g_fs_root_lba:      dw FS_ROOT_LBA
g_fs_data_lba:      dw FS_DATA_LBA
g_current_psp:      dw 0
g_last_exit_code:   db 0

fs_cur_size:        dw 0
fs_cur_lba:         dd 0
fs_cur_entry:       dw 0
fs_new_cluster:     dw 0

fat_cache:          times 512 db 0

saved_user_ds:      dw 0
saved_buf_off:      dw 0
saved_buf_seg:      dw 0
saved_write_size:   dw 0
filename_buf:       times 32 db 0

; ATA driver state (moved here from IO.ASM)
ata_buf:            dw 0
ata_buf_seg:        dw 0
ata_lba:            dd 0

; NUL-terminated messages (io_scr_puts is NUL-terminated)
msg_disk_err:       db 'DISK ERROR',0
msg_fs_err:         db 'FS MOUNT ERROR',0
msg_panic:          db 13,10,'NETDOS FATAL EXCEPTION ',0
msg_panic2:         db 13,10,'SYSTEM HALTED',0
msg_no_space_err:   db 'No space',0
bsod_emoji:         db ':(', 0
bsod_title:         db 'ERROR!', 0
bsod_line1:         db 'There are some issues with your PC that may prevent the system', 0
bsod_line2:         db 'from functioning, resulting in an error screen being displayed', 0
bsod_code_prefix:   db 'STOP CODE: ', 0
bsod_exc_prefix:    db 'EXCEPTION: ', 0
bsod_hint:          db 'System halted.', 0

bsod_name_div0:     db 'DIVIDE_BY_ZERO', 0
bsod_name_ovf:      db 'OVERFLOW', 0
bsod_name_inv:      db 'ILLEGAL_INSTRUCTION', 0
bsod_name_unknown:  db 'UNKNOWN_EXCEPTION', 0

data_end:
DATA_SIZE equ data_end

section .text
; (end)
