BITS 16
ORG 0x100

SYS_FILE_OPEN   equ 0x30
SYS_FILE_READ   equ 0x31
SYS_FILE_WRITE  equ 0x32
SYS_SCR_STRING  equ 0x09

VIDEO_SEG       equ 0xB800
VIDEO_COLS      equ 80
VIDEO_ROWS      equ 25

MAX_FILE_SIZE   equ 45000

start:
    mov ax, cs
    mov ds, ax
    mov es, ax

    mov ax, 0x0003
    int 0x10

    call parse_args

    call load_file

    mov word [cur_off], 0
    mov word [top_row], 0
    mov byte [modified], 0

main_loop:
    call redraw
    call read_key
    call handle_key
    jmp main_loop

parse_args:
    push ax
    push bx
    push cx
    push si
    push di

    mov si, 0x0081
    mov cl, [0x0080]
    xor ch, ch
    test cx, cx
    jz .done

.skip_ws:
    lodsb
    dec cx
    jz .done
    cmp al, ' '
    je .skip_ws

    dec si
    inc cx
    mov di, filename
    mov bx, 30
    cmp cx, bx
    jbe .len_ok
    mov cx, bx
.len_ok:
.copy:
    lodsb
    dec cx
    jz .copy_done
    cmp al, ' '
    je .copy_done
    cmp al, 13
    je .copy_done
    stosb
    jmp .copy
.copy_done:
    mov byte [di], 0
.done:
    pop di
    pop si
    pop cx
    pop bx
    pop ax
    ret

load_file:
    push ax
    push bx
    push cx
    push dx
    push es

    cmp byte [filename], 0
    je .empty

    mov dx, filename
    mov ah, SYS_FILE_OPEN
    int 0x21
    jc .new_file
    cmp ax, MAX_FILE_SIZE
    ja .too_big

    push ds
    pop es
    mov bx, text_buf
    mov dx, filename
    mov ah, SYS_FILE_READ
    int 0x21
    jc .read_err
    mov [text_len], cx
    jmp .done

.new_file:
.empty:
    mov word [text_len], 0
    jmp .done

.too_big:
    mov word [text_len], 0
    mov dx, msg_too_big
    mov ah, SYS_SCR_STRING
    int 0x21
    jmp .done

.read_err:
    mov word [text_len], 0
    mov dx, msg_read_err
    mov ah, SYS_SCR_STRING
    int 0x21

.done:
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    ret

redraw:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es

    mov ax, VIDEO_SEG
    mov es, ax
    xor di, di
    mov ax, 0x0720
    mov cx, 2000
    rep stosw

    mov si, text_buf
    mov cx, [top_row]
    test cx, cx
    jz .start_disp
.skip:
    mov al, [si]
    cmp al, 10
    je .found_nl
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .start_disp
    inc si
    jmp .skip
.found_nl:
    inc si
    loop .skip

.start_disp:
    mov ax, VIDEO_SEG
    mov es, ax
    xor di, di
    xor dx, dx

.disp_loop:
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .disp_done
    cmp dh, VIDEO_ROWS
    jae .disp_done

    mov al, [si]
    cmp al, 10
    je .nl
    cmp al, 13
    je .skip_c

    mov [es:di], al
    inc di
    mov byte [es:di], 0x07
    inc di
    inc dl
    cmp dl, VIDEO_COLS
    jb .next
    xor dl, dl
    inc dh
    jmp .next
.skip_c:
    inc si
    jmp .disp_loop
.nl:
    inc dh
    xor dl, dl
    push ax
    mov al, dh
    xor ah, ah
    mov bx, 160
    mul bx
    mov di, ax
    pop ax
    inc si
    jmp .disp_loop
.next:
    inc si
    jmp .disp_loop
.disp_done:
    call update_cursor

    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

update_cursor:
    push ax
    push bx
    push cx
    push dx
    push si

    mov si, text_buf
    mov cx, [top_row]
    test cx, cx
    jz .scan
.skip:
    mov al, [si]
    cmp al, 10
    je .s_nl
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .scan
    inc si
    jmp .skip
.s_nl:
    inc si
    loop .skip

.scan:
    xor dh, dh
    xor dl, dl
.find:
    push ax
    mov ax, text_buf
    add ax, [cur_off]
    cmp si, ax
    pop ax
    jae .found
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .found
    mov al, [si]
    cmp al, 10
    je .f_nl
    cmp al, 13
    je .f_sk
    inc dl
    inc si
    jmp .find
.f_nl:
    inc dh
    xor dl, dl
    inc si
    jmp .find
.f_sk:
    inc si
    jmp .find
.found:
    mov ah, 0x02
    xor bh, bh
    int 0x10

    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

read_key:
    xor ah, ah
    int 0x16
    ret

handle_key:
    push ax

    test ah, ah
    jnz .scan

    cmp al, 13
    je .enter
    cmp al, 8
    je .backsp
    cmp al, 27
    je .quit
    cmp al, 19
    je .save
    cmp al, 17
    je .quit
    cmp al, 32
    jb .done
    cmp al, 126
    ja .done
    call do_insert
    jmp .done

.scan:
    cmp ah, 0x48
    je .up
    cmp ah, 0x50
    je .down
    cmp ah, 0x4B
    je .left
    cmp ah, 0x4D
    je .right
    cmp ah, 0x53
    je .del
    cmp ah, 0x47
    je .home
    cmp ah, 0x4F
    je .end
    jmp .done

.enter:
    mov al, 10
    call do_insert
    jmp .done
.backsp:
    call do_backspace
    jmp .done
.del:
    call do_del
    jmp .done
.up:
    call do_up
    jmp .done
.down:
    call do_down
    jmp .done
.left:
    call do_left
    jmp .done
.right:
    call do_right
    jmp .done
.home:
    call do_home
    jmp .done
.end:
    call do_end
    jmp .done
.save:
    call do_save
    jmp .done

.quit:
    cmp byte [modified], 0
    je .quit_now
    mov ax, 0x0003
    int 0x10
    mov dx, msg_quit
    mov ah, SYS_SCR_STRING
    int 0x21
    xor ah, ah
    int 0x16
    cmp al, 'y'
    je .quit_now
    cmp al, 'Y'
    je .quit_now
    jmp .done
.quit_now:
    mov ax, 0x4C00
    int 0x21

.done:
    pop ax
    ret

do_insert:
    push ax
    push bx
    push cx
    push si
    push di

    mov bx, [text_len]
    cmp bx, MAX_FILE_SIZE - 1
    jae .done

    mov si, text_buf
    add si, [text_len]
    dec si
    mov di, si
    inc di

    mov cx, [text_len]
    sub cx, [cur_off]
    jcxz .no_move

    std
    rep movsb
    cld

.no_move:
    mov di, text_buf
    add di, [cur_off]
    mov [di], al

    inc word [cur_off]
    inc word [text_len]
    mov byte [modified], 1
    call adjust_scroll

.done:
    pop di
    pop si
    pop cx
    pop bx
    pop ax
    ret

do_backspace:
    push ax
    push cx
    push si
    push di

    cmp word [cur_off], 0
    je .done

    dec word [cur_off]
    jmp do_del_common

.done:
    pop di
    pop si
    pop cx
    pop ax
    ret

do_del:
    push ax
    push cx
    push si
    push di

    mov ax, [cur_off]
    cmp ax, [text_len]
    jae .done

do_del_common:
    mov si, text_buf
    add si, [cur_off]
    inc si
    mov di, text_buf
    add di, [cur_off]

    mov cx, [text_len]
    sub cx, [cur_off]
    dec cx
    jcxz .no_move

    rep movsb

.no_move:
    dec word [text_len]
    mov byte [modified], 1
    call adjust_scroll

do_del.done:
    pop di
    pop si
    pop cx
    pop ax
    ret

do_left:
    cmp word [cur_off], 0
    je .done
    dec word [cur_off]
    call adjust_scroll
.done:
    ret

do_right:
    mov ax, [cur_off]
    cmp ax, [text_len]
    jae .done
    inc word [cur_off]
    call adjust_scroll
.done:
    ret

do_up:
    push ax
    push bx
    push cx
    push dx
    push si

    cmp word [cur_off], 0
    je .done

    mov si, text_buf
    add si, [cur_off]
    xor cx, cx

.fcur:
    cmp si, text_buf
    jb .done
    dec si
    mov al, [si]
    cmp al, 10
    je .fcur_done
    inc cx
    jmp .fcur

.fcur_done:
    cmp si, text_buf
    jb .goto_top
    dec si

.fprev:
    cmp si, text_buf
    jb .goto_top
    mov al, [si]
    cmp al, 10
    je .fprev_done
    dec si
    jmp .fprev

.fprev_done:
    inc si
    push si
    xor dx, dx
.prev_len:
    mov al, [si]
    cmp al, 10
    je .prev_len_done
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .prev_len_done
    cmp al, 13
    je .prev_len_skip
    inc dx
.prev_len_skip:
    inc si
    jmp .prev_len
.prev_len_done:
    pop si
    cmp cx, dx
    jbe .col_ok
    mov cx, dx
.col_ok:
    mov ax, si
    sub ax, text_buf
    add ax, cx
    mov [cur_off], ax
    jmp .done

.goto_top:
    push cx
    mov si, text_buf
    xor cx, cx
.l0:
    mov al, [si]
    cmp al, 10
    je .l0_done
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .l0_done
    cmp al, 13
    je .l0_skip
    inc cx
.l0_skip:
    inc si
    jmp .l0
.l0_done:
    pop ax
    cmp ax, cx
    jbe .col0_ok
    mov ax, cx
.col0_ok:
    mov [cur_off], ax

.done:
    call adjust_scroll
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

do_down:
    push ax
    push bx
    push cx
    push dx
    push si

    mov si, text_buf
    add si, [cur_off]
    xor cx, cx

.fcur:
    mov al, [si]
    cmp al, 10
    je .fcur_done
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .at_last
    cmp al, 13
    je .fcur_skip
    inc cx
.fcur_skip:
    inc si
    jmp .fcur

.at_last:
    mov ax, [text_len]
    mov [cur_off], ax
    jmp .done

.fcur_done:
    inc si
    push si
    xor dx, dx
.next_len:
    mov al, [si]
    cmp al, 10
    je .next_len_done
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .next_len_done
    cmp al, 13
    je .next_len_skip
    inc dx
.next_len_skip:
    inc si
    jmp .next_len
.next_len_done:
    pop si
    cmp cx, dx
    jbe .col_ok
    mov cx, dx
.col_ok:
    mov ax, si
    sub ax, text_buf
    add ax, cx
    mov [cur_off], ax

.done:
    call adjust_scroll
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

do_home:
    push ax
    push si

    mov si, text_buf
    add si, [cur_off]
.hl:
    cmp si, text_buf
    jb .at0
    dec si
    mov al, [si]
    cmp al, 10
    je .found
    jmp .hl
.found:
    inc si
    mov ax, si
    sub ax, text_buf
    mov [cur_off], ax
    jmp .done
.at0:
    mov word [cur_off], 0
.done:
    call adjust_scroll
    pop si
    pop ax
    ret

do_end:
    push ax
    push bx
    push si

    mov si, text_buf
    add si, [cur_off]
.el:
    mov al, [si]
    cmp al, 10
    je .found
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .atend
    inc si
    jmp .el
.found:
    mov ax, si
    sub ax, text_buf
    mov [cur_off], ax
    jmp .done
.atend:
    mov ax, [text_len]
    mov [cur_off], ax
.done:
    call adjust_scroll
    pop si
    pop bx
    pop ax
    ret

adjust_scroll:
    push ax
    push bx
    push cx
    push si

    mov si, text_buf
    xor cx, cx
.grow:
    mov ax, text_buf
    add ax, [cur_off]
    cmp si, ax
    jae .got
    mov al, [si]
    cmp al, 10
    je .inc
    mov bx, text_buf
    add bx, [text_len]
    cmp si, bx
    jae .got
    inc si
    jmp .grow
.inc:
    inc cx
    inc si
    jmp .grow

.got:
    mov ax, [top_row]
    add ax, VIDEO_ROWS - 1
    cmp cx, ax
    jb .chk_top
    mov ax, cx
    sub ax, VIDEO_ROWS - 2
    mov [top_row], ax
    jmp .done

.chk_top:
    cmp cx, [top_row]
    jae .done
    mov [top_row], cx

.done:
    pop si
    pop cx
    pop bx
    pop ax
    ret

do_save:
    push ax
    push bx
    push cx
    push dx
    push es

    cmp byte [filename], 0
    je .noname

    push ds
    pop es
    mov bx, text_buf
    mov dx, filename
    mov cx, [text_len]
    mov ah, SYS_FILE_WRITE
    int 0x21
    jc .err

    mov byte [modified], 0
    mov dx, msg_saved
    mov ah, SYS_SCR_STRING
    int 0x21
    jmp .done

.noname:
    mov dx, msg_no_name
    mov ah, SYS_SCR_STRING
    int 0x21
    jmp .done

.err:
    mov dx, msg_save_err
    mov ah, SYS_SCR_STRING
    int 0x21

.done:
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    ret

text_len:   dw 0
cur_off:    dw 0
top_row:    dw 0
modified:   db 0
filename:   times 32 db 0

msg_too_big:    db 13, 10, 'File too big!', 13, 10, '$'
msg_read_err:   db 13, 10, 'Read error!', 13, 10, '$'
msg_save_err:   db 13, 10, 'Save error!', 13, 10, '$'
msg_saved:      db 13, 10, '[Saved]', 13, 10, '$'
msg_quit:       db 13, 10, 'Quit without saving? (y/n) $'
msg_no_name:    db 13, 10, 'No filename!', 13, 10, '$'

text_buf:   times MAX_FILE_SIZE db 0
