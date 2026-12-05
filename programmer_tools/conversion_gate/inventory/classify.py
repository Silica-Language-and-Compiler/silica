import os
S=os.environ.get('INVENTORY_SCRATCH',os.path.join(os.environ.get('TMPDIR','/tmp'),'conversion_inventory'))
import os,re,sys
root=S+'/tip_clear-on-release/compiler/src/emitter/STM32-L476RG_raw'
ns={}
for l in open(S+'/numstat.txt'):
    a,d,p=l.rstrip('\n').split('\t'); ns[p]=(a,d)
def cls(p):
    b=os.path.basename(p)
    ex={
    'board_pack.silica':('mixed','chip + board facts in one file: 87 non-comment lines naming chip/board'),
    'pack_descriptions.silica':('chip','tag to register-description module map (RM0351 modules)'),
    'transport_pack.silica':('board','transports the board release provides'),
    'terms/prims/prims_pin.silica':('mixed','ISA call lowering + board pin table via `use board_pack` (board_name, pin_class)'),
    'terms/prims/prims_device.silica':('mixed','ISA lowering + `use board_pack` window check, "Register32 only", target label'),
    'terms/file_io_inline.silica':('mixed','ISA structure + platform fact "no filesystem" in `.error` text'),
    'terms/prims/prims_memory_spaces.silica':('mixed','ISA lowering + chip reason (no cache) + board name string'),
    'emitter_core.silica':('mixed','ISA emitter + target_name, unsupported_prim_reason strings (platform)'),
    'terms/prims/prims.silica':('ISA','one `.error` label string names the target'),
    'terms/ffi_foreign.silica':('ISA','AAPCS call block; `.error` label names the target'),
    'shared/arm_vr.silica':('ISA','VR homes; `.cpu cortex-m4 / .fpu fpv4-sp-d16` header is a chip flag'),
    'module_linkage.silica':('ISA',''),
    'shared/reg_conventions.silica':('ISA',''),
    }
    if p in ex: return ex[p]
    if p.endswith('.silica'):
        if p.startswith('board/pack/'): return ('chip','generated/hand-written RM0351 register description')
        if p.startswith('board/tests/pins/'): return ('board','board pin test program')
        return ('ISA','')
    r={
    'board/runtime/rt_state.S':('ISA','state chains; 0 chip words'),
    'board/runtime/rt_frame.S':('ISA','frame regions; 0 chip words'),
    'board/runtime/rt_string.S':('ISA',''),
    'board/runtime/rt_list.S':('ISA',''),
    'board/runtime/rt_float.S':('ISA','soft/float helpers'),
    'board/runtime/rt_ordering.S':('ISA',''),
    'board/runtime/rt_transport.S':('ISA','ETF/transport builtins; link driver would be board (none yet)'),
    'board/runtime/rt_heap.S':('mixed','ISA allocator + two arenas named by linker symbols (SRAM1/SRAM2 = chip map)'),
    'board/runtime/rt_ffi.S':('mixed','AAPCS call (ISA) + MPU region 1 guard (4 chip addresses)'),
    'board/runtime/rt_actors.S':('mixed','ISA scheduler/actors; 6 chip address lines (SysTick, SCB ICSR), wfi idle; largest file'),
    'board/runtime/rt_supervisors.S':('mixed','ISA supervisors; 0 chip addresses (3 chip-word lines)'),
    'board/runtime/rt_failure.S':('mixed','ISA failure paths; fault registers CFSR/HFSR/MPU (chip/ISA system)'),
    'board/runtime/rt_support.S':('mixed','ISA helpers (checked i64, memcpy) + board window table, pin table, LED GPIO'),
    'board/runtime/rt_console.S':('mixed','USART2 on PA2/PA3 at 115200 (chip driver, board choice) + exit/abort protocol'),
    'board/runtime/rt_start.S':('mixed','ISA setup (VTOR, CPACR, MPU) + chip clock/zeroing + board console order'),
    'board/runtime/rt_vectors.S':('mixed','Cortex-M exception vectors (ISA) + STM32L476 IRQ map (chip)'),
    'board/runtime/rt_stubs.S':('mixed','runtime stubs; deleted on clear-on-release'),
    'board/runtime/rt_defs.h':('mixed','ISA ACB/message/chunk layouts + RCC/GPIO/USART/SCB addresses'),
    'board/runtime/silica_stm32l476rg.ld':('mixed','chip memory regions + board stack budgets'),
    'board/runtime/silica_stm32l476rg_flash.ld':('mixed','chip memory regions + board stack budgets'),
    'board/tools/build_image.sh':('mixed','Arm toolchain (ISA) + L476 linker scripts (chip) + image rules (board)'),
    'board/tools/list_runtime_stubs.sh':('mixed','lists runtime symbol stubs (ISA)'),
    'board/tools/run_on_board.py':('board','OpenOCD / ST-LINK loader and console runner'),
    'board/tools/run_in_qemu.py':('board','QEMU b-l475e-iot01a runner'),
    'board/tools/compare_sout.sh':('board','output comparison helper'),
    'board/tools/run_pin_tests.sh':('board','pin test driver'),
    'board/tests/pins/compare_scout_normalized.sh':('board',''),
    'board/tests/smoke_actor/main.S':('board','hand-written smoke image'),
    'board/tests/smoke_return42/main.S':('board','hand-written smoke image'),
    'board/tests/smoke_return42/out/smoke_return42.bin':('board','built artifact tracked in git'),
    'board/README.md':('board','doc'),'board/QEMU.md':('board','doc'),'BOARD_DESCRIPTION.md':('board','doc'),
    'board/tests/pins/README.md':('board','doc'),'board/tests/pins/hand/README.md':('board','doc'),
    }
    if p in r: return r[p]
    if p.endswith('.golden_fail') or p.endswith('.scout') or p.endswith('.wait_for_exit') or p.endswith('.combined'): return ('board','pin test golden / marker')
    if p.endswith('.gitkeep'): return ('n/a','placeholder')
    if p.endswith('_bak'): return ('n/a','stale backup file tracked in git')
    return ('?','')
rows=[]
for dp,dn,fn in os.walk(root):
    for f in fn:
        p=os.path.relpath(os.path.join(dp,f),root)
        n=0 if p.endswith('.bin') else open(os.path.join(root,p),'rb').read().count(b'\n')
        rows.append((p,n))
rows.append(('board/runtime/rt_stubs.S',0))
rows.sort()
print('TOTAL',len(rows))
import collections
c=collections.Counter(); cl=collections.Counter(); cll=collections.Counter()
out=[]
for p,n in rows:
    k,why=cls(p)
    ch=''
    if p in ns:
        a,d=ns[p]; ch='D (-%s)'%d if p=='board/runtime/rt_stubs.S' else '+%s/-%s'%(a,d)
    k2=('deleted' if p=='board/runtime/rt_stubs.S' else k); c[k2]+=1; cl[k2]+=n
    out.append((p,n,k,ch,why))
for k in c: print(k,c[k],cl[k])
open(S+'/classified.tsv','w').write('\n'.join('\t'.join(map(str,o)) for o in out))
