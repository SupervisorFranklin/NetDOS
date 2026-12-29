; =============================================================================
; CMD.ASM - NetDOS Command Processor (v1.2)
;   * read_line now uses SYS_CMD_READLINE (NDSIS §0Ah)
;   * do_dir switches DS to ES (DISKBUF) before SYS_SCR_STRING
;   * do_type sets ES:BX and restores DS
; =============================================================================
BITS 16
ORG 0

SYS_KBD_READ     equ 0x01
SYS_SCR_CHAR     equ 0x02
SYS_SCR_STRING   equ 0x09
SYS_CMD_READLINE equ 0x0A
SYS_FILE_OPEN    equ 0x30
SYS_FILE_READ    equ 0x31
SYS_FILE_DELETE  equ 0x33
SYS_DIR_ENUM     equ 0x34
SYS_PROG_EXEC    equ 0x40
SYS_PROG_EXIT    equ 0x4C

cmd_entry:
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFFE

    mov dx, banner
    mov ah, SYS_SCR_STRING
    int 0x21

.main_loop:
    call show_prompt
    call read_line
    call parse_command
    jmp .main_loop

show_prompt:
    push ax
    mov ah, SYS_SCR_CHAR
    mov al, 'A'
    int 0x21
    mov al, ':'
    int 0x21
    mov al, '\'
    int 0x21
    mov al, '>'
    int 0x21
    mov al, ' '
    int 0x21
    pop ax
    ret

; read_line -> uses SYS_CMD_READLINE (AL=max, [0]=actual, [n+1]=0Dh)
read_line:
    push ax
    push cx
    push dx
    push si

    mov dx, cmd_line
    mov al, 120
    mov ah, SYS_CMD_READLINE
    int 0x21

    ; turn into NUL-terminated string at cmd_line+1
    mov cl, [cmd_line]
    xor ch, ch
    mov si, cmd_line+1
    add si, cx
    mov byte [si], 0

    pop si
    pop dx
    pop cx
    pop ax
    ret

parse_command:
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    mov si, cmd_line+1         ; string starts at [1]

.skip_ws:
    lodsb
    cmp al, ' '
    je .skip_ws
    cmp al, 0
    je .done
    dec si

    mov di, cmd_word
.extract:
    lodsb
    cmp al, ' '
    je .got_cmd
    cmp al, 0
    je .got_cmd
    stosb
    jmp .extract
.got_cmd:
    mov byte [di], 0

.arg_skip:
    lodsb
    cmp al, ' '
    je .arg_skip
    cmp al, 0
    je .no_arg
    dec si
    mov di, cmd_arg
.arg_loop:
    lodsb
    cmp al, 0
    je .arg_done
    stosb
    jmp .arg_loop
.arg_done:
    mov byte [di], 0
    jmp .check
.no_arg:
    mov byte [cmd_arg], 0

.check:
    mov si, cmd_word
    call to_upper

    mov si, cmd_word
    mov di, str_dir
    call str_eq
    jc .cmd_dir

    mov si, cmd_word
    mov di, str_type
    call str_eq
    jc .cmd_type

    mov si, cmd_word
    mov di, str_cls
    call str_eq
    jc .cmd_cls

    mov si, cmd_word
    mov di, str_ver
    call str_eq
    jc .cmd_ver

    mov si, cmd_word
    mov di, str_help
    call str_eq
    jc .cmd_help

    mov si, cmd_word
    mov di, str_run
    call str_eq
    jc .cmd_run

    mov dx, msg_unknown
    mov ah, SYS_SCR_STRING
    int 0x21
    jmp .done

.cmd_dir:
    call do_dir
    jmp .done
.cmd_type:
    call do_type
    jmp .done
.cmd_cls:
    call do_cls
    jmp .done
.cmd_ver:
    call do_ver
    jmp .done
.cmd_help:
    call do_help
    jmp .done
.cmd_run:
    call do_run
    jmp .done

.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; DIR: SYS_DIR_ENUM returns ES:SI=name (DISKBUF segment)
do_dir:
    push ax
    push bx
    push cx
    push dx
    push si
    push es

    xor bx, bx
.dir_loop:
    mov ah, SYS_DIR_ENUM
    int 0x21
    jc .dir_end

    ; print name (ES:SI -> switch DS=ES)
    push ax
    push ds
    mov ax, es
    mov ds, ax
    mov dx, si
    mov ah, SYS_SCR_STRING
    int 0x21
    pop ds
    pop ax

    mov dx, msg_size
    mov ah, SYS_SCR_STRING
    int 0x21

    pop ax
    push ax
    call print_dec
    pop ax

    mov dx, msg_crlf
    mov ah, SYS_SCR_STRING
    int 0x21

    inc bx
    jmp .dir_loop

.dir_end:
    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; TYPE: read file to SEG_USER:0100 then print (restore DS)
do_type:
    push ax
    push bx
    push cx
    push dx
    push si
    push es
    push ds

    mov dx, cmd_arg
    mov ah, SYS_FILE_OPEN
    int 0x21
    jc .type_err

    ; read into SEG_USER:0100
    mov ax, 0x1000
    mov es, ax
    mov bx, 0x0100
    mov ah, SYS_FILE_READ
    int 0x21
    jc .type_err

    ; print from SEG_USER:0100
    push ds
    mov ax, 0x1000
    mov ds, ax
    mov si, 0x0100
    mov ah, SYS_SCR_STRING
    int 0x21
    pop ds
    jmp .done

.type_err:
    mov dx, msg_file_err
    mov ah, SYS_SCR_STRING
    int 0x21

.done:
    pop ds
    pop es
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

do_cls:
    push ax
    mov ax, 0x0003
    int 0x10
    pop ax
    ret

do_ver:
    push dx
    mov dx, msg_ver
    mov ah, SYS_SCR_STRING
    int 0x21
    pop dx
    ret

do_help:
    push dx
    mov dx, msg_help
    mov ah, SYS_SCR_STRING
    int 0x21
    pop dx
    ret

do_run:
    push ax
    push dx
    mov dx, cmd_arg
    mov ah, SYS_PROG_EXEC
    int 0x21
    jc .run_err
    jmp .done
.run_err:
    mov dx, msg_run_err
    mov ah, SYS_SCR_STRING
    int 0x21
.done:
    pop dx
    pop ax
    ret

to_upper:
    push ax
    push si
.loop:
    lodsb
    test al, al
    jz .done
    cmp al, 'a'
    jb .next
    cmp al, 'z'
    ja .next
    sub al, 32
    mov [si-1], al
.next:
    jmp .loop
.done:
    pop si
    pop ax
    ret

str_eq:
    push ax
    push si
    push di
.loop:
    mov al, [si]
    mov ah, [di]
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
    jne .not_eq
    test al, al
    jz .eq
    inc si
    inc di
    jmp .loop
.eq:
    stc
    pop di
    pop si
    pop ax
    ret
.not_eq:
    clc
    pop di
    pop si
    pop ax
    ret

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
    mov ah, SYS_SCR_CHAR
    int 0x21
    loop .print_loop
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; data
cmd_line:    times 128 db 0
cmd_word:    times 32  db 0
cmd_arg:     times 64  db 0

banner:      db 'NetDOS VERSION 1.0', 13, 10
             db 'HUAFALIN 2026 (c) COPYRIGHT', 13, 10
             db 'COMMAND V1.0', 13, 10, '$'

str_dir:     db 'DIR', 0
str_type:    db 'TYPE', 0
str_cls:     db 'CLS', 0
str_ver:     db 'VER', 0
str_help:    db 'HELP', 0
str_run:     db 'RUN', 0

msg_unknown:  db 'Bad command or file name', 13, 10, '$'
msg_file_err: db 'File not found', 13, 10, '$'
msg_run_err:  db 'Cannot execute', 13, 10, '$'
msg_size:     db '  SIZE: $'
msg_crlf:     db 13, 10, '$'

msg_ver:     db 'NetDOS Version 1.0 (16-bit real mode)', 13, 10, '$'
msg_help:    db 'Commands: DIR TYPE RUN DEL CLS VER HELP', 13, 10, '$'
