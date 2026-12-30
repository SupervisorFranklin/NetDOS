# NetDOS

> A from-scratch 16-bit real-mode DOS-like operating system. Just a "toy" :)

[![Language](https://img.shields.io/badge/language-x86%20Assembly-blue.svg)](BOOTLOADER.ASM)
[![Bits](https://img.shields.io/badge/mode-16--bit%20real%20mode-orange.svg)]()
[![License](https://img.shields.io/badge/license-GPL--2.0-green.svg)](LICENSE)

**NetDOS** is a complete, self-written 16-bit real-mode operating system built from the ground up. It includes its own bootloader, kernel, custom filesystem, command-line interpreter, and a full-screen text editor. The entire system depends only on **NASM** and **Python 3** — no third-party OS code is used.

---

## Features

- **Custom boot sector** (512 bytes)  
  Probes conventional memory (64 KB → 640 KB, printing progress KB-by-KB in the style of early PC POST memory tests), then loads the kernel via BIOS `INT 13h`.

- **16-bit real-mode kernel** (~4 KB)  
  Initializes screen, keyboard, timer, and disk; installs exception handlers; mounts the filesystem; and hands control to the command interpreter.

- **Custom filesystem — NETFS**  
  Superblock + FAT + root directory + data area. Supports open, read, write, delete, and directory enumeration.

- **DOS-style command interpreter**  
  Prompt `A:\>` with commands: `DIR`, `TYPE`, `RUN`, `CLS`, `VER`, `HELP`.

- **Text editor** (`EDITOR.COM`)  
  Full-screen editing with cursor movement, insert/delete, and save. Supports text files up to ~45 KB.

- **Executable support**  
  Loads and runs `.COM`-style programs (loaded at `1000h:0100h` with a PSP). Example: `HELLO.COM`.

- **Memory management**  
  MCB-chain based `ALLOC` / `FREE` (implemented in the kernel for programs to call).

- **Blue Screen of Death (BSOD)**  
  Division by zero, overflow, illegal instruction, and other exceptions trigger a Windows 8-style blue screen and halt the system.

- **ATA/IDE driver**  
  LBA28 PIO mode sector read/write.

---

## Project Structure

```
.
├── BOOTLOADER.ASM      # Boot sector (512 bytes, ORG 0x7C00)
├── KERNEL.ASM          # Kernel core (ORG 0, loaded at 0900h:0000h)
├── IO.ASM              # I/O subsystem: screen / keyboard / timer / ATA driver
│                       # (included by KERNEL.ASM)
├── CMD.ASM             # Command interpreter (loaded at 0F00h:0000h)
├── EDITOR.ASM          # Text editor (.COM program, loaded at 1000h:0100h)
├── HELLO.ASM           # Sample .COM program
├── makefile            # Build script: assemble, generate FS metadata, create disk image
├── files.py            # File list and data-area allocation plan for the image
├── make_fat.py         # Generates the FAT table
├── make_superblock.py  # Generates the NETFS superblock
├── makedir.py          # Generates root directory entries
├── LICENSE             # GPL-2.0
└── build/              # Build artifacts (gitignored)
```

---

## Getting Started

### Requirements

- [NASM](https://www.nasm.us/) (x86 assembler)
- [Python 3](https://www.python.org/)
- [QEMU](https://www.qemu.org/) (`qemu-system-i386`)
- GNU Make + a POSIX shell environment  
  (Linux, macOS, WSL, MSYS2, or Git Bash all work)

### Building

```bash
make            # equivalent to `make image` — produces build/netdos.img
make info       # show source / artifact sizes and disk layout
make layout     # show data-area file layout
make clean      # remove build/
```

The makefile assumes the `python3` command is available. If your environment only has `python`, build with:

```bash
make PY=python
```

### Running

```bash
make run          # QEMU with display off, monitor on stdio
make run-curses   # QEMU with terminal curses display
make debug        # QEMU + GDB stub (-s -S), log written to build/qemu.log
```

Or launch the image directly:

```bash
qemu-system-i386 -drive format=raw,file=build/netdos.img,if=ide,index=0 -boot c
```

---

## Usage

After boot you are greeted by the NetDOS command line:

```
NetDOS VERSION 1.0
HUAFALIN 2026 (c) COPYRIGHT
COMMAND V1.0
A:\> 
```

### Available Commands

| Command          | Description                                      |
|------------------|--------------------------------------------------|
| `DIR`            | List files in the root directory and their sizes |
| `TYPE <file>`    | Display the contents of a text file              |
| `RUN <file>`     | Execute a `.COM` program (e.g. `RUN HELLO.COM`)  |
| `CLS`            | Clear the screen                                 |
| `VER`            | Show version information                         |
| `HELP`           | List available commands                          |

### Running the Editor

```
A:\> RUN EDITOR.COM HELLO.TXT
```

#### Editor Keybindings

| Key              | Action                                          |
|------------------|-------------------------------------------------|
| Printable chars  | Insert                                          |
| `Enter`          | New line                                        |
| `Backspace`      | Delete previous character                       |
| `Delete`         | Delete character under cursor                   |
| Arrow keys       | Move cursor                                     |
| `Home` / `End`   | Beginning / end of line                         |
| `Ctrl+S`         | Save                                            |
| `Esc` / `Ctrl+Q` | Quit (prompts if there are unsaved changes)     |

---

## Disk Layout

The image is a 1.44 MB (2880-sector) raw floppy disk image with the following layout:

| LBA | Size     | Content                                      |
|-----|----------|----------------------------------------------|
| 0   | 1 sector | Boot sector (`bootloader.bin`)               |
| 1   | 16 sectors | Kernel (`kernel.sys`)                      |
| 17  | 8 sectors  | Command interpreter (`cmd.bin`)            |
| 25  | 1 sector | NETFS superblock (magic `NETFS`)             |
| 26  | 1 sector | FAT table (256 entries × 2 bytes)            |
| 27  | 4 sectors  | Root directory (up to 64 entries, 32 bytes each) |
| 31  | remaining | Data area (allocated according to `files.py`) |

Default files present in the image: `HELLO.TXT`, `HELLO.COM`, `HELLO.DAT`, `EDITOR.COM`.

### NETFS Overview

- **Superblock** (LBA 25)  
  Magic `NETFS`, version, root directory LBA, max files (64), data-area LBA, FAT LBA, cluster size.

- **FAT** (LBA 26)  
  256 16-bit entries. `0` = free, `0xFFFF` = end-of-chain, otherwise next cluster number.

- **Directory entry** (32 bytes, starting at LBA 27)  
  - Filename (up to 24 bytes)  
  - Starting cluster (offset 24)  
  - File size (offset 26)  
  - Sector count (offset 28)  
  First byte `0x00` or `0xFF` marks a free entry.

- **Cluster size**  
  1 cluster = 1 sector (512 bytes).

---

## System Calls (`INT 21h`)

NetDOS provides a DOS-like `INT 21h` interface. The function number is placed in `AH`:

| AH   | Name              | Description                                                                 |
|------|-------------------|-----------------------------------------------------------------------------|
| `01h` | `SYS_KBD_READ`    | Read one key, return in `AL`                                                |
| `02h` | `SYS_SCR_CHAR`    | Output character in `AL`                                                    |
| `09h` | `SYS_SCR_STRING`  | Output `$`-terminated string at `DS:DX`                                     |
| `0Ah` | `SYS_CMD_READLINE`| Read a line of input (`DS:DX` → buffer, `AL` = max length)                  |
| `30h` | `SYS_FILE_OPEN`   | Open file (`DS:DX` = filename), returns size in `CX`                        |
| `31h` | `SYS_FILE_READ`   | Read file into `ES:BX`                                                      |
| `32h` | `SYS_FILE_WRITE`  | Write file (`CX` = length, data at `ES:BX`)                                 |
| `33h` | `SYS_FILE_DELETE` | Delete file                                                                 |
| `34h` | `SYS_DIR_ENUM`    | Enumerate directory entry (`BX` = index)                                    |
| `40h` | `SYS_PROG_EXEC`   | Execute `.COM` program (`DS:DX` = filename)                                 |
| `48h` | `SYS_ALLOC_MEM`   | Allocate memory via MCB (`BX` = number of paragraphs)                       |
| `49h` | `SYS_FREE_MEM`    | Free MCB pointed to by `ES`                                                 |
| `4Ah` | `SYS_RESIZE_MEM`  | Resize memory block (defined but not yet wired into the dispatcher)         |
| `4Ch` | `SYS_PROG_EXIT`   | Exit program (`AL` = exit code)                                             |

On error the carry flag (`CF`) is set and the error code is returned in `AH`:

| Code | Meaning              |
|------|----------------------|
| `01h` | Invalid function     |
| `02h` | File not found       |
| `03h` | Path not found       |
| `04h` | Too many open files  |
| `05h` | Access denied        |
| `06h` | Invalid handle       |
| `07h` | Insufficient memory  |
| `08h` | Insufficient space   |
| `09h` | Format error         |
| `0Ah` | File too large       |
| `0Bh` | Disk I/O error       |
| `0Ch` | Not a COM file       |
| `0Dh` | Invalid parameter    |

---

## Memory Map

| Segment | Purpose                                      |
|---------|----------------------------------------------|
| `0900h` | Kernel code / data                           |
| `0B00h` | Kernel data area (`SEG_KDATA`)               |
| `0B80h` | Kernel stack (`SEG_KSTACK`)                  |
| `0C00h` | Disk buffer (`SEG_DISKBUF`)                  |
| `0F00h` | Command interpreter (`SEG_CMD`)              |
| `1000h` | User program area (`SEG_USER`; `.COM` loaded at offset `0100h`) |

---

## Known Limitations

- Single-tasking, no protected mode, no paging.
- Flat root directory only (no subdirectories). Maximum 64 files. Individual files limited to ~63.5 KB by the 16-bit size field (editor itself limits to ~45 KB).
- `SYS_RESIZE_MEM` is defined but not yet connected to the `INT 21h` dispatcher.
- `CMD.ASM` help text mentions `DEL`, but the command parser does not implement it yet.
- The boot sector uses CHS reads for the kernel and is therefore limited to kernels that fit within the first 18 sectors.

---

## License

This project is released under the [GPL-2.0](LICENSE) license.
```
