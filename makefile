NASM := nasm
PY   := python3
BUILD:= build

BOOT   := $(BUILD)/bootloader.bin
KERNEL := $(BUILD)/kernel.sys
CMD    := $(BUILD)/cmd.bin
HELLO  := $(BUILD)/hello.com
EDITOR := $(BUILD)/editor.com

IMG    := $(BUILD)/netdos.img
TOTAL_SECTORS := 2880          # 1.44 MB

LBA_BOOT   := 0
LBA_KERNEL := 1
LBA_CMD    := 17
LBA_SB     := 25
LBA_FAT    := 26
LBA_ROOT   := 27
LBA_DATA   := 31

.PHONY: all image clean run run-curses debug info layout
all: image

# ---------- 目录 ----------
$(BUILD):
	@mkdir -p $(BUILD)

# ---------- 汇编 ----------
$(BOOT): BOOTLOADER.ASM | $(BUILD)
	$(NASM) -f bin -l $(BUILD)/bootloader.lst -o $@ $<

$(KERNEL): KERNEL.ASM IO.ASM | $(BUILD)
	$(NASM) -f bin -l $(BUILD)/kernel.lst -o $@ KERNEL.ASM

$(CMD): CMD.ASM | $(BUILD)
	$(NASM) -f bin -l $(BUILD)/cmd.lst -o $@ $<

$(HELLO): HELLO.ASM | $(BUILD)
	$(NASM) -f bin -l $(BUILD)/hello.lst -o $@ $<

$(EDITOR): EDITOR.ASM | $(BUILD)
	$(NASM) -f bin -l $(BUILD)/editor.lst -o $@ $<

# ---------- 数据文件 ----------
$(BUILD)/hello.txt: | $(BUILD)
	@$(PY) -c "d=b'Hello from NetDOS! This is HELLO.TXT.\r\n'; open('$@','wb').write(d + b'\x00' * (512 - len(d)))"

$(BUILD)/hello.dat: | $(BUILD)
	@$(PY) -c "open('$@','wb').write(b'\x00' * 512)"

# ---------- 文件系统元数据 ----------
# make_fat.py 先跑，产出 layout 清单供 image 目标使用
$(BUILD)/fat.bin: make_fat.py files.py $(HELLO) $(EDITOR) $(BUILD)/hello.txt $(BUILD)/hello.dat | $(BUILD)
	@$(PY) make_fat.py

$(BUILD)/rootdir.bin: makedir.py files.py $(HELLO) $(EDITOR) | $(BUILD)
	@$(PY) makedir.py

$(BUILD)/superblock.bin: make_superblock.py | $(BUILD)
	@$(PY) make_superblock.py

# ---------- 布局清单 ----------
# 由 files.py 生成: 名字|路径|LBA|扇区数
$(BUILD)/layout.txt: files.py $(HELLO) $(EDITOR) $(BUILD)/hello.txt $(BUILD)/hello.dat | $(BUILD)
	@$(PY) -c "import sys; sys.path.insert(0,'.'); \
from files import plan; \
items,_=plan(); \
[print(f'{n}|{p}|{31+c}|{sc}') for n,p,s,sc,c in items]" > $@
	@echo ">> 布局 (由 files.py 生成)"
	@cat $@

# ============================================================
#  镜像组装
# ============================================================
define put
	$(eval __sz := $(shell stat -c%s $(1)))
	$(eval __sec:= $(shell echo $$(( (__sz + 511) / 512 ))))
	@if [ $(__sec) -gt $(3) ]; then \
	    echo "!! $(notdir $(1)): $(__sz) B = $(__sec) 扇区, 超出配额 $(3)"; exit 1; \
	fi
	@printf '   %-16s LBA %-4s %6d B  %3d sec\n' $(notdir $(1)) $(2) $(__sz) $(__sec)
	@dd if=$(1) of=$(IMG) bs=512 seek=$(2) conv=notrunc status=none
endef

image: $(BOOT) $(KERNEL) $(CMD) $(HELLO) $(EDITOR) \
       $(BUILD)/superblock.bin $(BUILD)/fat.bin $(BUILD)/rootdir.bin \
       $(BUILD)/layout.txt
	@echo ">> Building disk image ($(TOTAL_SECTORS) sectors)"
	@dd if=/dev/zero of=$(IMG) bs=512 count=$(TOTAL_SECTORS) status=none
	$(call put,$(BOOT),$(LBA_BOOT),1)
	$(call put,$(KERNEL),$(LBA_KERNEL),16)
	$(call put,$(CMD),$(LBA_CMD),8)
	$(call put,$(BUILD)/superblock.bin,$(LBA_SB),1)
	$(call put,$(BUILD)/fat.bin,$(LBA_FAT),1)
	$(call put,$(BUILD)/rootdir.bin,$(LBA_ROOT),8)
	@echo "   -- 数据区 (按 files.py 分配) --"
	@while IFS='|' read -r nm pth lba sec; do \
	    [ -z "$$nm" ] && continue; \
	    printf '   %-16s LBA %-4s %6d B  %3d sec\n' "$$nm" "$$lba" \
	        $$(stat -c%s "$$pth") "$$sec"; \
	    dd if="$$pth" of=$(IMG) bs=512 seek="$$lba" conv=notrunc status=none; \
	done < $(BUILD)/layout.txt
	@echo ">> Image: $(IMG) ($$(( $(TOTAL_SECTORS) / 2 )) KB)"

# ============================================================
#  运行 / 调试
# ============================================================
QEMU := qemu-system-i386

run: image
	$(QEMU) -drive format=raw,file=$(IMG),if=ide,index=0 -boot c \
	        -display none -serial null -monitor stdio

run-curses: image
	$(QEMU) -drive format=raw,file=$(IMG),if=ide,index=0 -boot c \
	        -display curses -serial null

debug: image
	$(QEMU) -drive format=raw,file=$(IMG),if=ide,index=0 -boot c \
	        -display none -serial null -monitor stdio \
	        -s -S -no-reboot -d int,cpu_reset -D $(BUILD)/qemu.log

# ============================================================
#  诊断
# ============================================================
info: image
	@echo "== 源码 / 二进制大小 =="
	@for f in BOOTLOADER.ASM KERNEL.ASM IO.ASM CMD.ASM HELLO.ASM EDITOR.ASM; do \
	    printf '  %-16s %6d B\n' $$f $$(stat -c%s $$f); \
	done
	@echo "== 产物大小 =="
	@for f in $(BOOT) $(KERNEL) $(CMD) $(HELLO) $(EDITOR); do \
	    printf '  %-16s %6d B  %3d sec\n' $$f $$(stat -c%s $$f) \
	        $$(( ($$(stat -c%s $$f) + 511) / 512 )); \
	done
	@echo "== 磁盘布局 =="
	@echo "  BOOT $(LBA_BOOT)  KERNEL $(LBA_KERNEL)  CMD $(LBA_CMD)  SB $(LBA_SB)  FAT $(LBA_FAT)  ROOT $(LBA_ROOT)  DATA $(LBA_DATA)"
	@ls -l $(IMG)

layout: $(BUILD)/layout.txt
	@cat $(BUILD)/layout.txt

clean:
	rm -rf $(BUILD)

