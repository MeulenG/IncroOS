; *************************
; General x86 Real Mode Memory Map:
;   - 0x00000000 - 0x000003FF - Real Mode Interrupt Vector Table
;   - 0x00000400 - 0x000004FF - BIOS Data Area
;   - 0x00000500 - 0x00007BFF - Kernel
;   - 0x00007C00 - 0x00007DFF - Stage 1 (512 Bytes)
;   - 0x00007E00 - 0x0009FFFF - Stage 2
;   - 0x000A0000 - 0x000BFFFF - Video RAM (VRAM) Memory
;   - 0x000B0000 - 0x000B7777 - Monochrome Video Memory
;   - 0x000B8000 - 0x000BFFFF - Color Video Memory
;   - 0x000C0000 - 0x000C7FFF - Video ROM BIOS
;   - 0x000C8000 - 0x000EFFFF - BIOS Shadow Area
;   - 0x000F0000 - 0x000FFFFF - System BIOS
; *************************
; *************************
;    Real Mode 16-Bit 
; - Uses the native Segment:offset memory model
; - Limited to 1MB of memory
; - No memory protection or virtual memory
; *************************
bits	16

org     0x7E00
jmp Stage2_Entry

;*******************************************************
;	Preprocessor directives 16-BIT MODE
;*******************************************************
%include "../includes/stdio16.inc"
%include "../includes/Macros.inc"
%include "../includes/GlobalDefines.inc"
%include "../includes/cpu.inc"
%include "../includes/Gdt.inc"
%include "../includes/Idt.inc"
%include "../includes/A20.inc"

;*******************************************************
;	Data Section
;*******************************************************
%include "../includes/DataSection.inc"
%include "../includes/BootInfo.inc"

;*******************************************************
;	STAGE 2 ENTRY POINT
;
;		-Store BIOS information
;		-Load Kernel
;		-Install GDT; go into protected mode (pmode)
;		-Jump to Stage 3
;*******************************************************
FixCS:
    ; Fix segment registers to 0
	xor 	ax, ax
	mov		ds, ax
	mov		es, ax

	; Set stack
	mov		ss, ax
	mov		ax, 0x7E00
	mov		sp, ax

	; Done, now we need interrupts again
	sti

	; Enable A20 Line
	call    EnableA20_KKbrd_Out

	; Install our GDT
    call    GdtInstall

	; IDTR still holds the real-mode IVT, so an IRQ in protected mode would triple fault
	cli
	mov eax, cr0
	or eax, 1
	mov cr0, eax
   	jmp 0x18:pmode

pmode:
    mov ax, DATA_SEGMENT
    mov ds, ax
    mov eax, cr0
    and eax, 0xFFFFFFFE
    mov cr0, eax
    jmp 0x0:unreal

unreal:
   	sti

   	xor ax, ax
	mov ds, ax
	; Step 0. Save DL
	mov 	byte [bPhysicalDriveNum], dl

	; Step 1. Calculate FAT32 Data Sector
	xor		eax, eax
	mov 	al, [0x7C00 + 0x10]
	mov 	ebx, dword [0x7C00 + 0x24]
	mul 	ebx
	xor 	ebx, ebx
	mov 	bx, word [0x7C00 + 0x0E]
	add 	eax, ebx
	mov 	dword [0x7C00 + 0x34], eax

	; Step 2. Read FAT Table
	mov 	esi, dword [0x7C00 + 0x2C]

	; Read Loop
	.cLoop:
		; Root directory clusters go to 0x10000, clear of stage2 (0x7E00) even with 32KB clusters
		mov 	bx, 0x1000
		mov 	es, bx
		xor 	bx, bx

		; ReadCluster returns next cluster in chain
		call 	ReadCluster
		push 	esi

		; Step 3. Parse entries and look for kernel
		xor 	di, di
		mov 	si, syskrnldr
		mov 	cx, 0x000B
		mov 	dx, 0x0020
		;mul by bSectorsPerCluster

		; End of root?
		.EntryLoop:
			cmp 	[es:di], ch
			je 		.cEnd

			; No, phew, lets check if filename matches
			cld
			pusha
        	repe    cmpsb
        	popa
        	jne 	.Next

        	; YAY WE FOUND IT!
        	; Get clusterLo & clusterHi
			mov 	eax, dword [es:di + 0x1C]
			mov 	[KernelSize], eax
        	push    word [es:di + 14h]
        	push    word [es:di + 1Ah]
        	pop     esi
        	pop 	eax ; fix stack
        	call 	LoadFile
			ret

        	; Next entry
        	.Next:
        		add     di, 0x20
        		dec 	dx
        		jnz 	.EntryLoop

		; Dont loop if esi is above 0x0FFFFFFF5
		pop 	esi
		cmp 	esi, 0x0FFFFFF8
		jb 		.cLoop

	; Ehh if we reach here, not found :s
	.cEnd:
    mov si, ErrorFixCS
    call Puts16
	cli
	hlt

; **************************
; Load 2 Stage Bootloader
; IN:
; 	- ESI Start cluster of file
; **************************
LoadFile:
	; Lets load the fuck out of this file
	; Step 1. Setup buffer
	mov dword [writepos], 0x100000

	; Load
	.cLoop:
		; Each cluster lands at 0x20000 first. At 0x500 a 16KB cluster reached the FAT sector
		; buffer at 0x4000 (overwritten before the copy) and a 32KB one reached stage2 itself.
		mov 	bx, 0x2000
		mov 	es, bx
		xor 	bx, bx
		; Clustertime
		call 	ReadCluster

		; Save next cluster - ReadCluster returns it in ESI
		push esi

		; Setup copy
		; source: temp buffer
		mov esi, 0x20000
		; destination: high memory
		mov edi, dword [writepos]
		movzx ecx, byte [0x7C00 + 0x0D]
		; sectors_per_cluster * 128 dwords (= * 512 / 4)
		shl ecx, 7

		.copy:
			a32 mov eax, [esi]
			a32 mov [edi], eax
			add esi, 4
			add edi, 4
			dec ecx
			jnz .copy

		; Restore next cluster for the comparison
		pop esi

		; Advance writepos by sectors_percluster * bytespersector
		movzx 	eax, byte [0x7C00 + 0x0D]
		shl eax, 9
		add 	dword [writepos], eax

		; Check
		cmp 	esi, 0x0FFFFFF8
		jb 		.cLoop

	; Done, jump
	mov 	dl, byte [bPhysicalDriveNum]
	mov 	dh, 4
	jmp     CheckCPU

	; Safety catch
	cli
	hlt


; **************************
; FAT ReadCluster
; IN:
;	- ES:BX Buffer
;	- SI ClusterNum
;
; OUT:
;	- ESI NextClusterInChain
; **************************
ReadCluster:
	pusha

	; Save Bx
	push 	bx

	; Calculate Sector
	; FirstSectorofCluster = ((N – 2) * BPB_SecPerClus) + FirstDataSector;
	; 32-bit, a 16-bit mul wraps 32MB into the data area
	xor 	ebx, ebx
	xor 	ecx, ecx
	mov 	eax, esi
	sub 	eax, 2
	mov 	bl, byte [0x7C00 + 0x0D]
	mul 	ebx
	add 	eax, dword [0x7C00 + 0x34]
	add 	eax, dword [0x7C00 + 0x1C]

	; Eax is now the sector of data
	pop 	bx
	mov 	cl, byte [0x7C00 + 0x0D]

	; Read
	call 	ReadSector

	; Save position
	mov 	word [0x7C00 + 0x3C], bx
	push 	es

	; Si still has cluster num, call next
	call 	GetNextCluster
	mov 	dword [0x7C00 + 0x38], esi

	; Restore
	pop 	es

	; Done
	popa
	mov 	bx, word [0x7C00 + 0x3C]
	mov 	esi, dword [0x7C00 + 0x38]
	ret

; **************************
; BIOS ReadSector 
; IN:
; 	- ES:BX: Buffer
;	- AX: Sector start
; 	- CX: Sector count
;
; Registers:
; 	- Conserves all but ES:BX
; **************************
ReadSector:
	push si
	; Error Counter
	.Start:
		mov 	di, 5

	.sLoop:
		; Save states
		push 	eax
		push 	ebx
		push 	ecx

		; DAP.offset <- BX
		mov [DAP + 4], bx

		; DAP.segment <- ES
		mov [DAP + 6], es

		; DAP.lba low 32 bits <- EAX
		mov dword [DAP + 8], eax

		; DAP.lba high 32 bits <- 0
		mov dword [DAP + 12], 0

        ; Bios Disk Read -> 01 sector
		mov		ah, 0x42
		mov 	dl, byte [bPhysicalDriveNum]
		mov		si, DAP
		int 	0x13
		jnc 	.Success

	.Fail:
		; HAHA fuck you
		xor 	ax, ax
		int 	0x13
		dec 	di
		pop 	ecx
		pop 	ebx
		pop 	eax
		jnz 	.sLoop
		
		; silent halt
		cli
		hlt

	.Success:
		; Next sector
		pop 	ecx
		pop 	ebx
		pop 	eax

		add 	bx, word [0x7C00 + 0x0B]
		jnc 	.SkipEs
		mov 	dx, es
		add 	dh, 0x10
		mov 	es, dx

	.SkipEs:
		inc 	eax
		loop 	.Start

	; Done
	pop si
	ret

; **************************
; GetNextCluster
; IN:
; 	- SI ClusterNum
;
; OUT:
;	- ESI NextClusterNum
;
; Registers:
; 	- Trashes EAX, BX, ECX, EDX, ES
; **************************
GetNextCluster:
	; Calculte Sector in FAT
	; 32-bit, since cluster * 4 overflows 16 bits from cluster 16384
	mov 	eax, esi
	shl 	eax, 2 			; REM * 4, since entries are 32 bits long, and not 8
	xor 	edx, edx
	movzx 	ecx, word [0x7C00 + 0x0B]
	div 	ecx
	add 	eax, dword [0x7C00 + 0x1C]
	movzx 	ecx, word [0x7C00 + 0x0E]
	add 	eax, ecx
	push 	dx

	; AX contains sector
	; DX contains remainder
	mov 	ecx, 1
	mov 	bx, 0x0000
	mov 	es, bx
	mov 	bx, 0x4000
	push 	es
	push 	bx

	; Read Sector
	call 	ReadSector
	pop 	bx
	pop 	es

	; Find Entry
	pop 	dx
	xchg 	si, dx
	mov 	esi, dword [es:bx + si]
	ret

Stage2_Entry:
    ; Load File
    call    FixCS


CheckCPU:
    ; Is this CPU eligible?
    call    DetectCPU

SetVideoMode:
    mov ax, 0x0000
    mov es, ax
    mov di, 0x7000        ; scratch buffer for VBE info
    mov ax, 0x4F01
    mov cx, 0x4112
    int 0x10
    cmp ax, 0x004F
    jne ReadError

    mov ax, 0x4F02
    mov bx, (0x4112 | 0x4000)
    int 0x10
    cmp ax, 0x004F
    jne ReadError
	mov eax, dword [0x7028]   ; framebuffer address is at offset 40 in mode info block
    
    ; Memory map, VBE mode info and boot details for the kernel, while BIOS calls still work
    call    BuildBootInfo

    ;-------------------------------;
	;   Install our IDT		        ;
	;-------------------------------;
    call    InstallIDT
    
	;-------------------------------;
	;   Get Ready For PMode		    ;
	;-------------------------------;
    ; Interrupts stay off from here on: IDTR points at the real-mode IVT until the kernel loads its own IDT
    cli
    mov     eax,cr0             ; Set the A-register to control register 0.
    
    OR      eax, (1 << 0)       ; Set The PM-bit, which is the 0th bit.
        
    mov     cr0,eax             ; Set control register 0 to the A-register.

    jmp     CODE_DESC:LoaderEntry32  ; Get outta this cursed Real Mode

ReadError:
End:
    hlt
    jmp End
ALIGN   32
BITS    32
;*******************************************************
;	Preprocessor directives 32-BIT MODE
;*******************************************************
%include "../includes/stdio32.inc"
%include "../includes/Paging.inc"
;%include "../includes/Gdt64.inc"
;******************************************************
;	ENTRY POINT For STAGE 3
;******************************************************
LoaderEntry32:
    ;-------------------------------;
	;   Setup segments and stack	;
	;-------------------------------;
	mov ax, DATA_SEGMENT
	mov ds, ax
	mov es, ax
	mov fs, ax
	mov ss, ax
	mov gs, ax
    
	; Copy kernel from 0x500 to 0x100000 (1MB mark)
	; mov esi, 0x00000500
	; mov edi, 0x00100000
	; mov ecx, dword [KernelSize]
	; rep movsb

	; Disable paging temporarily before setting up 64-bit paging
	mov eax, cr0
    and eax, 01111111111111111111111111111111b
    mov cr0, eax

	;-------------------------------;
	;   Setup 64-bit Paging Tables  ;
	;-------------------------------;
	; Memory layout for page tables:
	;   0x1000-0x1FFF: PML4 (Page Map Level 4)
	;   0x2000-0x2FFF: PDPT (Page Directory Pointer Table) - 4 entries
	;   0x3000-0x3FFF: PD[0] - maps 0x00000000-0x3FFFFFFF (0-1GB)
	;   0x4000-0x4FFF: PD[1] - maps 0x40000000-0x7FFFFFFF (1-2GB)
	;   0x5000-0x5FFF: PD[2] - maps 0x80000000-0xBFFFFFFF (2-3GB)
	;   0x6000-0x6FFF: PD[3] - maps 0xC0000000-0xFFFFFFFF (3-4GB)
	; Identity maps the first 4GB of physical memory using 2MB pages
	
	mov edi, 0x1000
	xor eax, eax				; EAX = 0 for clearing
	mov ecx, 6144				; Clear 6144 DWORDs (24KB) — covers 0x1000-0x6FFF
	rep stosd					; Zero out page table region
	mov edi, 0x1000				; Reset EDI to start of PML4

	mov DWORD [edi], 0x2003
	mov DWORD [edi + 4], 0		; Explicitly set upper 32 bits to 0

	; PDPT at 0x2000: 4 entries for 4 PDs
	mov edi, 0x2000
	mov DWORD [edi + 0],  0x3003   ; PDPT[0] → PD at 0x3000 (0–1GB)
	mov DWORD [edi + 4],  0
	mov DWORD [edi + 8],  0x4003   ; PDPT[1] → PD at 0x4000 (1–2GB)
	mov DWORD [edi + 12], 0
	mov DWORD [edi + 16], 0x5003   ; PDPT[2] → PD at 0x5000 (2–3GB)
	mov DWORD [edi + 20], 0
	mov DWORD [edi + 24], 0x6003   ; PDPT[3] → PD at 0x6000 (3–4GB)
	mov DWORD [edi + 28], 0

	; Fill all 4 PDs with 2MB identity pages (2048 entries total)
	mov edi, 0x3000
	xor ebx, ebx
	mov ecx, 2048               ; 4 PDs × 512 entries
    
.SetEntry:
	mov eax, ebx				; Copy physical address to eax
	or eax, 0x83					; Present + writable + 2MB page (PS)
	mov DWORD [edi], eax		; Write lower 32 bits of PD entry
	mov DWORD [edi + 4], 0		; Write upper 32 bits (0 for addresses < 4GB)
	add ebx, 0x200000			; Next 2MB physical page
	add edi, 8					; Next page directory entry (8 bytes)
	loop .SetEntry				; Repeat for all 512 entries

	mov eax, cr4
    or eax, 1 << 5				; Set PAE bit (bit 5)
    mov cr4, eax

	mov eax, 0x1000
	mov cr3, eax				; Set CR3 to point to PML4

	mov ecx, 0xC0000080			; EFER MSR
    rdmsr						; Read current EFER value
    or eax, 1 << 8				; Set LME bit (Long Mode Enable)
    wrmsr						; Write back to EFER

	mov eax, cr0
    or eax, 1 << 31				; Set PG bit (bit 31) to enable paging
    mov cr0, eax				; Long mode is now active

	push CODE64_DESC			; Push 64-bit code segment selector
	push LoaderEntry64			; Push offset
	retf						; Far return to enter 64-bit mode

ALIGN   64
BITS    64
;*******************************************************
;	Preprocessor directives 64-BIT MODE
;*******************************************************
%include "../includes/stdio64.inc"
;******************************************************
;	ENTRY POINT For STAGE 4
;******************************************************
LoaderEntry64:
    ; Disable interrupts
	cli
    ; Setup data segments
    mov ax, DATA_SEGMENT64
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    ; Setup stack pointer, ensure 16-byte alignment
    mov rsp, 0x90000
    ; Jump to next stage
    jmp Continue_Part3


Continue_Part3:
	; RDI is the first argument of kMain in the System V ABI
	mov rdi, BootInfoBlock
	jmp 0x100000

DAP:
    db 0x10           ; packet size
    db 0              ; reserved
.count:
    dw 1              ; sectors to transfer
.offset:
    dw 0              ; dest offset (filled at runtime)
.segment:
    dw 0              ; dest segment (filled at runtime)
.lba:
    dq 0              ; 64-bit LBA (filled at runtime)