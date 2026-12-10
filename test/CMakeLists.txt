set(INST "${CMAKE_BINARY_DIR}/inst")
set(RUN "${INST}/bin/v3compat-run")

# Tests run against the installed layout, which is what ships.
add_custom_target(stage ALL COMMAND ${CMAKE_COMMAND} --install "${CMAKE_BINARY_DIR}" --prefix "${INST}"
                  DEPENDS v3compat v3compat-run VERBATIM)

add_executable(hello_dyn hello.c)
add_executable(hello_static hello.c)
target_link_options(hello_static PRIVATE -static)
add_executable(exitcode exitcode.c)
add_executable(proc proc.c)
add_executable(expect expect.c)
add_executable(avx2prog avx2prog.S)
add_executable(flagrepro flagrepro.c)
add_executable(fault_state fault_state.c)
add_executable(flags_kept flags_kept.c)
add_executable(lean_call lean_call.c)
add_executable(bmi_inline bmi_inline.c)
add_executable(vec_inline vec_inline.c)
add_executable(fma_inline fma_inline.c)
add_executable(cross_inline cross_inline.c)
add_executable(block_end block_end.c)
add_executable(seq_rwx seq_rwx.c)
add_executable(gather gather.c)
target_compile_options(gather PRIVATE -O1 -w)
target_link_options(gather PRIVATE -static)
add_executable(map32 map32.c)
target_link_options(map32 PRIVATE -static)
add_executable(fs_operand fs_operand.c)
target_link_options(fs_operand PRIVATE -static)
add_executable(seg_threads seg_threads.c)
target_link_libraries(seg_threads PRIVATE pthread)
target_link_options(seg_threads PRIVATE -static)
add_executable(seg_operand seg_operand.c)
target_link_options(seg_operand PRIVATE -static -no-pie)
target_compile_options(seg_operand PRIVATE -fno-pie -O0)
add_executable(bench_bmi bench_bmi.c)
add_executable(misc_forms misc_forms.c)
add_executable(refuse_forms refuse_forms.c)
add_executable(approx approx.c)
target_link_libraries(approx PRIVATE m)
target_compile_options(approx PRIVATE -O1 -ffp-contract=off)
add_library(lzlib SHARED lzlib.c)
target_compile_options(lzlib PRIVATE -mlzcnt)
add_executable(lzcnt_dyn lzcnt.c)
target_link_libraries(lzcnt_dyn PRIVATE ${CMAKE_DL_LIBS})
target_compile_options(lzcnt_dyn PRIVATE -mlzcnt)
add_executable(lzcnt_static lzcnt.c)
target_link_options(lzcnt_static PRIVATE -static)
target_compile_options(lzcnt_static PRIVATE -mlzcnt)
target_link_options(avx2prog PRIVATE -nostdlib -static)

function(v3test name)
  add_test(NAME ${name} COMMAND $<TARGET_FILE:expect> ${ARGN})
endfunction()
v3test(hello-dynamic stdout-has hello exit 0 -- ${RUN} -- $<TARGET_FILE:hello_dyn>)
v3test(hello-static stdout-has hello exit 0 -- ${RUN} -- $<TARGET_FILE:hello_static>)
v3test(exit-code exit 42 -- ${RUN} -- $<TARGET_FILE:exitcode>)
v3test(sigterm signal 15 -- ${RUN} -- $<TARGET_FILE:exitcode> term)
v3test(maps-has-dynamorio stdout-has dynamorio-mapped exit 0 -- ${RUN} $<TARGET_FILE:proc> maps)
v3test(exec-child-has-dynamorio stdout-has dynamorio-mapped exit 0 -- ${RUN} $<TARGET_FILE:proc> exec)
v3test(native-bypass stdout-has dynamorio-absent exit 1 -- env V3COMPAT_NATIVE=1 ${RUN} $<TARGET_FILE:proc> maps)
# V3COMPAT_UNPROTECTED_GENCODE=1 reaches DynamoRIO as -protect_mask 0: its generated code is no longer mapped r-x.
v3test(gencode-protected stdout-has gencode-readonly exit 0 -- ${RUN} $<TARGET_FILE:proc> gencode)
v3test(gencode-unprotected stdout-has gencode-writable exit 0 -- env V3COMPAT_UNPROTECTED_GENCODE=1 ${RUN} $<TARGET_FILE:proc> gencode)

# --- Exec: the client must follow every way into a new program, in every libc shape. ---
set(B ${CMAKE_CURRENT_BINARY_DIR})
function(shape name src)  # a glibc build of src: dyn, static, spie
  foreach(kind dyn static spie)
    add_executable(${name}_${kind} ${src})
    target_compile_options(${name}_${kind} PRIVATE ${ARGN})
    target_link_libraries(${name}_${kind} PRIVATE ${CMAKE_DL_LIBS} pthread)
  endforeach()
  target_link_options(${name}_static PRIVATE -static)
  target_compile_options(${name}_spie PRIVATE -fPIE)
  target_link_options(${name}_spie PRIVATE -static-pie)
  target_compile_options(${name}_dyn PRIVATE -fPIE)
endfunction()
shape(lz lzcnt.c -mlzcnt)
shape(execer execer.c)
shape(selfprobe selfprobe.c)
shape(clone3 clone3.c)
shape(vfork_sig vfork_sig.c)
shape(vfork_exit vfork_exit.c)
shape(vfork_kill vfork_kill.c)
shape(vfork_sigign vfork_sigign.c)
add_executable(selfprobe_nopie selfprobe.c)
target_link_options(selfprobe_nopie PRIVATE -no-pie)
target_compile_options(selfprobe_nopie PRIVATE -fno-pie)
target_link_libraries(selfprobe_nopie PRIVATE pthread)
add_executable(argv0 argv0.c)
add_executable(ids_static ids.c)
target_link_options(ids_static PRIVATE -static)
add_executable(exitcode_static exitcode.c)
target_link_options(exitcode_static PRIVATE -static)

# musl is a different libc and loader; CI installs musl-tools.
find_program(MUSL_GCC musl-gcc)
set(M ${B}/musl)
set(MUSL_OUT "")
function(musl name src)
  add_custom_command(OUTPUT ${M}/${name} COMMAND ${CMAKE_COMMAND} -E make_directory ${M}
    COMMAND ${MUSL_GCC} -O1 -g -w ${ARGN} -o ${M}/${name} ${CMAKE_CURRENT_SOURCE_DIR}/${src}
    DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/${src} VERBATIM)
  set(MUSL_OUT ${MUSL_OUT} ${M}/${name} PARENT_SCOPE)
endfunction()
if(MUSL_GCC)
  musl(lz_mdyn lzcnt.c -mlzcnt)
  musl(lz_mstatic lzcnt.c -mlzcnt -static)
  musl(execer_mdyn execer.c)
  musl(execer_mstatic execer.c -static)
  musl(selfprobe_mdyn selfprobe.c)
  musl(selfprobe_mstatic selfprobe.c -static)
  musl(clone3_mdyn clone3.c)
  musl(clone3_mstatic clone3.c -static)
  add_custom_target(musl_progs ALL DEPENDS ${MUSL_OUT})
endif()
add_test(NAME musl-available COMMAND sh -c "[ -n '${MUSL_GCC}' ] || [ \"$V3COMPAT_CI\" != 1 ]")

# Scripts: the interpreter is a built test binary, as an image may have no shell.
foreach(k dyn static)
  file(WRITE ${B}/shebang_${k} "#!${B}/lz_${k} translated
")
  execute_process(COMMAND chmod +x ${B}/shebang_${k})
endforeach()
file(WRITE ${B}/shebang_chain "#!${B}/shebang_dyn
")
execute_process(COMMAND chmod +x ${B}/shebang_chain)
file(WRITE ${B}/not_exec "plain data
")
execute_process(COMMAND chmod 644 ${B}/not_exec)

set(EXEC_TESTS "")
function(dir name execer mode child)
  v3test(exec-${name} stdout-has PASS exit 0 -- ${RUN} -- ${execer} ${mode} ${child} ${ARGN})
  set_tests_properties(exec-${name} PROPERTIES TIMEOUT 120)
endfunction()
set(EXECERS dyn=$<TARGET_FILE:execer_dyn> static=$<TARGET_FILE:execer_static>)
set(CHILDREN gdyn=$<TARGET_FILE:lz_dyn> gstatic=$<TARGET_FILE:lz_static> gspie=$<TARGET_FILE:lz_spie>)
if(MUSL_GCC)
  list(APPEND EXECERS mdyn=${M}/execer_mdyn mstatic=${M}/execer_mstatic)
  list(APPEND CHILDREN mdyn=${M}/lz_mdyn mstatic=${M}/lz_mstatic)
endif()
foreach(c ${CHILDREN})
  string(REGEX REPLACE "=.*" "" cn ${c}) 
  string(REGEX REPLACE ".*=" "" cp ${c})
  v3test(translated-${cn} stdout-has PASS exit 0 -- ${RUN} -- ${cp} translated)
  foreach(e ${EXECERS})
    string(REGEX REPLACE "=.*" "" en ${e})
    string(REGEX REPLACE ".*=" "" ep ${e})
    dir(plain-${en}-${cn} ${ep} plain ${cp})
  endforeach()
endforeach()
# Every other way in, between a few libc pairs.
set(PAIRS "dyn:gstatic" "static:gdyn" "dyn:gspie" "static:gspie")
if(MUSL_GCC)
  list(APPEND PAIRS "mstatic:mdyn" "mdyn:gstatic" "dyn:mstatic" "static:mdyn")
endif()
foreach(mode thread execveat-path execveat-dirfd fexecve-cloexec fexecve-memfd vfork spawn emptyenv nullenv)
  foreach(pair ${PAIRS})
    string(REGEX REPLACE ":.*" "" en ${pair})
    string(REGEX REPLACE ".*:" "" cn ${pair})
    foreach(e ${EXECERS})
      if(e MATCHES "^${en}=")
        string(REGEX REPLACE ".*=" "" ep ${e})
      endif()
    endforeach()
    foreach(c ${CHILDREN})
      if(c MATCHES "^${cn}=")
        string(REGEX REPLACE ".*=" "" cp ${c})
      endif()
    endforeach()
    dir(${mode}-${en}-${cn} ${ep} ${mode} ${cp})
  endforeach()
endforeach()
foreach(e ${EXECERS})
  string(REGEX REPLACE "=.*" "" en ${e})
  string(REGEX REPLACE ".*=" "" ep ${e})
  dir(reexec-${en} ${ep} reexec ${ep})
  dir(closedfds-${en} ${ep} closedfds ${ep})
  dir(shebang-${en} ${ep} shebang ${B}/shebang_dyn)
  dir(shebang-static-${en} ${ep} shebang ${B}/shebang_static)
  dir(shebang-chain-${en} ${ep} shebang ${B}/shebang_chain)
  dir(nullargv-plain-${en} ${ep} nullargv-plain ${B}/lz_static)
  dir(nullargv-script-${en} ${ep} nullargv-script ${B}/shebang_dyn)
  dir(regs-${en} ${ep} regs ${B}/not_exec)
  dir(failexec-${en} ${ep} failexec ${B}/not_exec)
endforeach()
# A launcher started with fds 0-2 closed.
add_test(NAME launcher-closed-fds COMMAND sh -c "exec ${RUN} -- $<TARGET_FILE:execer_static> childcheck 3 3>&1 <&- >&- 2>&-")
set_tests_properties(launcher-closed-fds PROPERTIES PASS_REGULAR_EXPRESSION PASS TIMEOUT 120)

# argv[0] is the program's own, through the launcher's PATH search and through exec.
add_test(NAME argv0-path COMMAND env PATH=${B} ${CMAKE_COMMAND} -E env ${RUN} -- argv0)
set_tests_properties(argv0-path PROPERTIES PASS_REGULAR_EXPRESSION "argv0=argv0
" TIMEOUT 120)
v3test(argv0-exec stdout-has "argv0=custom name" exit 0 -- ${RUN} -- $<TARGET_FILE:argv0> exec $<TARGET_FILE:argv0>)

# Exit status and signals come out unchanged, also from an exec'd child.
foreach(code 0 1 42 255)
  v3test(status-${code} exit ${code} -- ${RUN} -- $<TARGET_FILE:exitcode> ${code})
  v3test(status-exec-${code} exit ${code} -- ${RUN} -- $<TARGET_FILE:execer_dyn> plain $<TARGET_FILE:exitcode_static> ${code})
endforeach()
foreach(sig term=15 kill=9 segv=11 abrt=6)
  string(REGEX REPLACE "=.*" "" sn ${sig})
  string(REGEX REPLACE ".*=" "" sv ${sig})
  v3test(signal-${sn} signal ${sv} -- ${RUN} -- $<TARGET_FILE:exitcode> ${sn})
  v3test(signal-exec-${sn} signal ${sv} -- ${RUN} -- $<TARGET_FILE:execer_static> plain $<TARGET_FILE:exitcode> ${sn})
endforeach()

# Every register, vector and flag checked constantly under signals and code churn; the handler checks what it is shown.
# The control shows the checks can fail: a handler that flips a flag is caught.
add_executable(regstress regstress.c)
target_compile_options(regstress PRIVATE -O1 -w -ftls-model=local-exec)
target_link_options(regstress PRIVATE -static -pthread)
v3test(regstress stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:regstress> 8 10 sig jit)
v3test(regstress-control exit 77 -- ${RUN} -- $<TARGET_FILE:regstress> 8 10 badsig)
# SIGSTKFLT from another thread, a signal DynamoRIO may not always delay: it must not be delivered mid-fragment.
v3test(regstress-xlsig stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:regstress> 8 10 xlsig jit)
# SIGXCPU the kernel raises (kio.h): DynamoRIO took it for undelayable and crashed when it arrived in its own code.
v3test(regstress-kio stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:regstress> 8 10 kio jit)
# The scalar FMA sites in mmap'd code, signals from the kernel and from threads, every ymm and the GPRs checked.
v3test(regstress-fmajit stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:regstress> 8 10 fmajit sig kio)
# Those signals sent from outside to a process with no handler: it still dies of each.
add_executable(killed killed.c)
v3test(killed stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:killed>)
v3test(killed-native stdout-has PASS exit 0 -- $<TARGET_FILE:killed>)
# A real-time signal that kills the program at a full signal queue: the parent sees it killed by that signal.
add_executable(rt_fatal_fullq rt_fatal_fullq.c)
target_link_options(rt_fatal_fullq PRIVATE -pthread)
foreach(c main thread tgkill)
  v3test(rt-fatal-fullq-${c} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:rt_fatal_fullq> ${c})
  v3test(rt-fatal-fullq-${c}-native stdout-has PASS exit 0 -- $<TARGET_FILE:rt_fatal_fullq> ${c})
endforeach()
# A signal sent to a thread before DynamoRIO has initialized it goes to the program's handler.
add_executable(thread_start_sig thread_start_sig.c)
target_link_options(thread_start_sig PRIVATE -pthread)
v3test(thread-start-sig stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:thread_start_sig> 20)
v3test(thread-start-sig-native stdout-has ok exit 0 -- $<TARGET_FILE:thread_start_sig> 20)
# Flushes of a page with hot traces in it: the fork's trace and IBL deletion fixes.
add_executable(trace_flush trace_flush.c)
target_compile_options(trace_flush PRIVATE -O1)
target_link_options(trace_flush PRIVATE -pthread)
v3test(trace-flush stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:trace_flush> 10)
# A fault in a block flushed as its page switches to sandboxing: the fork's flushed-fragment translation fix.
add_executable(flushed_fault flushed_fault.c)
target_link_options(flushed_fault PRIVATE -pthread)
v3test(flushed-fault stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:flushed_fault> 10)
v3test(flushed-fault-native stdout-has ok exit 0 -- $<TARGET_FILE:flushed_fault> 2)
# A sandboxed block rebuilt while another thread rewrites its first instruction (crash 2): sandboxed from the
# start and once written (DR's default), under the client and on DynamoRIO alone.
add_executable(selfmod_race selfmod_race.c)
target_link_options(selfmod_race PRIVATE -pthread)
foreach(m default sandbox)
  set(_o "V3COMPAT_DR_OPTS=")
  set(_d "")
  if(m STREQUAL sandbox)
    set(_o "V3COMPAT_DR_OPTS=-sandbox_writable")
    set(_d -sandbox_writable)
  endif()
  v3test(selfmod-race-${m} stdout-has ok exit 0 -- env ${_o} ${RUN} -- $<TARGET_FILE:selfmod_race> 10)
  v3test(selfmod-race-${m}-alone stdout-has ok exit 0 -- "${V3COMPAT_DR_ROOT}/bin64/drrun" -no_enable_reset
         -no_ignore_syscalls ${_d} -- $<TARGET_FILE:selfmod_race> 10)
endforeach()
v3test(selfmod-race-native stdout-has ok exit 0 -- $<TARGET_FILE:selfmod_race> 2)
# A fault in a flushed block whose code was rewritten, or whose next page switched to sandboxing, since it was built.
add_executable(flushed_xl8 flushed_xl8.c)
target_link_options(flushed_xl8 PRIVATE -pthread)
v3test(flushed-rewrite stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:flushed_xl8> rewrite 5)
v3test(flushed-span stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:flushed_xl8> span 5)
v3test(flushed-rewrite-native stdout-has ok exit 0 -- $<TARGET_FILE:flushed_xl8> rewrite 1)
v3test(flushed-span-native stdout-has ok exit 0 -- $<TARGET_FILE:flushed_xl8> span 1)
# Module code rewritten in place keeps the rebuild: a fault it cannot translate stops the process (DynamoRIO's status 40)
# instead of reaching the handler at pc 0. The control writes the same bytes back, which the rebuild translates.
v3test(flushed-module stdout-has "deleted fragment" exit 40 -- sh -c "exec ${RUN} -- $<TARGET_FILE:flushed_xl8> module 5 2>&1")
v3test(flushed-module-same stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:flushed_xl8> module-same 5)
v3test(flushed-module-native stdout-has ok exit 0 -- $<TARGET_FILE:flushed_xl8> module 1)
# A call through NULL faults at pc 0 natively too: the handler must still get it.
add_executable(null_call null_call.c)
v3test(null-call stdout-has ok exit 0 -- ${RUN} -- $<TARGET_FILE:null_call>)
v3test(null-call-native stdout-has ok exit 0 -- $<TARGET_FILE:null_call>)
# Code generated and unmapped must be freed while another thread waits; the control has DynamoRIO's default back.
add_executable(jitgrowth jitgrowth.c)
target_link_options(jitgrowth PRIVATE -pthread)
v3test(jitgrowth stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:jitgrowth> 1000)
v3test(jitgrowth-control exit 1 -- env V3COMPAT_DR_OPTS=-ignore_syscalls ${RUN} -- $<TARGET_FILE:jitgrowth> 1000)
v3test(jitgrowth-native stdout-has PASS exit 0 -- $<TARGET_FILE:jitgrowth> 1000)
set_tests_properties(jitgrowth jitgrowth-control PROPERTIES TIMEOUT 300)

# What the app sees of its own executable (the client rewrites the calls that name it).
foreach(k dyn static spie nopie)
  v3test(selfprobe-${k} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:selfprobe_${k}> $<TARGET_FILE:selfprobe_${k}>)
endforeach()
if(MUSL_GCC)
  foreach(k mdyn mstatic)
    v3test(selfprobe-${k} stdout-has PASS exit 0 -- ${RUN} -- ${M}/selfprobe_${k} ${M}/selfprobe_${k})
  endforeach()
endif()

# A vfork child dying of a signal must not hang its parent, at the death or at the parent's own exit.
foreach(k dyn static spie)
  v3test(vfork-sig-${k} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:vfork_sig_${k}>)
  v3test(vfork-sig-term-${k} stdout-has ok signal 15 -- ${RUN} -- $<TARGET_FILE:vfork_sig_${k}> term)
  set_tests_properties(vfork-sig-${k} vfork-sig-term-${k} PROPERTIES TIMEOUT 60)
endforeach()
v3test(vfork-sig-native stdout-has PASS exit 0 -- $<TARGET_FILE:vfork_sig_static>)

# A vfork child sent a signal it ignores or handles before its exec must not die of it.
foreach(k dyn static spie)
  foreach(m ign handler)
    foreach(how clone3 vfork)
      v3test(vfork-sigign-${m}-${how}-${k} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:vfork_sigign_${k}> 30 ${m} ${how})
      set_tests_properties(vfork-sigign-${m}-${how}-${k} PROPERTIES TIMEOUT 60)
    endforeach()
  endforeach()
endforeach()
v3test(vfork-sigign-native stdout-has PASS exit 0 -- $<TARGET_FILE:vfork_sigign_static> 30 ign vfork)

# A process ending while a thread waits in vfork must not wait for the child.
foreach(k dyn static spie)
  v3test(vfork-exit-${k} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:vfork_exit_${k}> 3)
  set_tests_properties(vfork-exit-${k} PROPERTIES TIMEOUT 300)
endforeach()
v3test(vfork-exit-native stdout-has PASS exit 0 -- $<TARGET_FILE:vfork_exit_static> 3)
add_test(NAME vfork-exit-load COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/vfork_exit_load.sh" ${RUN} $<TARGET_FILE:vfork_exit_dyn> 60)
set_tests_properties(vfork-exit-load PROPERTIES TIMEOUT 200)
# vfork children SIGKILLed at any point, in their thread init too: the parent goes on. Killed from another process,
# one that died holding a DynamoRIO lock may end the process cleanly (status 89), never hang or crash it.
add_test(NAME vfork-kill COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/vfork_kill.sh" ${RUN} $<TARGET_FILE:vfork_kill_dyn> 50)
set_tests_properties(vfork-kill PROPERTIES TIMEOUT 60)
# A process ending, by a fault or an exit, while a vfork child shares its memory: native's status, the child unharmed.
add_executable(group_end group_end.c)
target_link_libraries(group_end PRIVATE pthread)
add_test(NAME vfork-group-end COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/vfork_group_end.sh" ${RUN} $<TARGET_FILE:group_end> 5)
add_test(NAME vfork-group-end-native COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/vfork_group_end.sh" env $<TARGET_FILE:group_end> 5)
set_tests_properties(vfork-group-end vfork-group-end-native PROPERTIES TIMEOUT 200 RESOURCE_LOCK group_end)
# Threads starting programs with posix_spawn at once, as Java does: every child exits 0 and posix_spawn never fails
# (a peer's vfork freed a child still in its exec; a restarted wait4 ran again for a reaped child).
add_executable(spawn_mt spawn_mt.c)
target_link_libraries(spawn_mt PRIVATE pthread)
v3test(spawn-mt stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:spawn_mt> 16 3)
v3test(spawn-mt-native stdout-has PASS exit 0 -- $<TARGET_FILE:spawn_mt> 16 3)
set_tests_properties(spawn-mt spawn-mt-native PROPERTIES TIMEOUT 60)
# Four threads spawn while two run code a third keeps replacing: a vfork child hidden for execve freed shared code one thread
# early (plan.md, "Java crashing while it spawns from several threads").
v3test(spawn-mt-churn stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:spawn_mt> 4 3 churn)
v3test(spawn-mt-churn-native stdout-has PASS exit 0 -- $<TARGET_FILE:spawn_mt> 4 3 churn)
set_tests_properties(spawn-mt-churn spawn-mt-churn-native PROPERTIES TIMEOUT 60)
# A read interrupted by signals returns what it does natively (a pending signal kept the syscall's restart context, #46).
# Only the cases that passed 20 of 20 under DynamoRIO and natively are registered: the others (eintr, ign-restart, ign-eintr,
# ign-storm, chld-io-eintr) depend on 20-30 ms sleeps and failed in local runs under load, natively too in part. Run all
# with `sig_restart 60`.
add_executable(sig_restart sig_restart.c)
target_link_libraries(sig_restart PRIVATE pthread)
foreach(c storm chld-storm chld-one)
  v3test(sig-restart-${c} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_restart> 30 ${c})
  v3test(sig-restart-${c}-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_restart> 30 ${c})
  set_tests_properties(sig-restart-${c} sig-restart-${c}-native PROPERTIES TIMEOUT 120)
endforeach()
# Signals arriving while another is delivered (pair, rt, held), and a handler that must run at once (#50; plan.md, "Signals under DynamoRIO").
add_executable(sig_nested sig_nested.c)
target_link_libraries(sig_nested PRIVATE pthread)
v3test(sig-nested stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_nested> 30)
v3test(sig-nested-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_nested> 30)
# sig_late is a delivery-latency test, not a proof there is no lost wakeup (i#6105, plan.md).
add_executable(sig_late sig_late.c)
target_link_libraries(sig_late PRIVATE pthread)
foreach(c read futex epoll nanosleep wait4 mmap)
  v3test(sig-late-${c} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_late> ${c} 200)
  v3test(sig-late-${c}-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_late> ${c} 200)
  set_tests_properties(sig-late-${c} sig-late-${c}-native PROPERTIES TIMEOUT 120)
endforeach()
set_tests_properties(sig-nested sig-nested-native PROPERTIES TIMEOUT 120)
# The app uses real-time signal 48, DynamoRIO's suspend signal, with a handler while the exit suspends its threads (#54, ADR 0013).
# Paced. `wait` (sigtimedwait on the app's own 48, which DynamoRIO's own instance must not take) holds since the per-process held list
# (#71); the unpaced burst is not registered (plan.md, Open items).
add_executable(suspend_sig suspend_sig.c)
target_link_libraries(suspend_sig PRIVATE pthread)
foreach(m handler ign wait)
  v3test(suspend-sig-${m} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:suspend_sig> ${m})
  v3test(suspend-sig-${m}-native stdout-has PASS exit 0 -- $<TARGET_FILE:suspend_sig> ${m})
  set_tests_properties(suspend-sig-${m} suspend-sig-${m}-native PROPERTIES TIMEOUT 120)
endforeach()
# The handler stays 200 us after each signal, so the next lands on a thread that blocks it (#61).
v3test(suspend-sig-linger stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:suspend_sig> handler 48 linger)
v3test(suspend-sig-linger-native stdout-has PASS exit 0 -- $<TARGET_FILE:suspend_sig> handler 48 linger)
set_tests_properties(suspend-sig-linger suspend-sig-linger-native PROPERTIES TIMEOUT 120)
# The kernel holds the signals the app blocks (#53): sigwaitinfo, sigtimedwait, sigwait and a signalfd see them in order and
# counted, as natively. sig_daemon is the daemon shape: every thread blocks SIGTERM, one waits for it.
add_executable(sig_daemon sig_daemon.c)
target_link_libraries(sig_daemon PRIVATE pthread)
foreach(w sigwaitinfo sigtimedwait sigwait signalfd)
  foreach(f proc thread)
    v3test(sig-daemon-${w}-${f} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_daemon> ${w} ${f} 5)
    v3test(sig-daemon-${w}-${f}-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_daemon> ${w} ${f} 5)
    set_tests_properties(sig-daemon-${w}-${f} sig-daemon-${w}-${f}-native PROPERTIES TIMEOUT 120)
  endforeach()
endforeach()
add_executable(sig_hold sig_hold.c)
target_link_libraries(sig_hold PRIVATE pthread)
v3test(sig-hold stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_hold>)
v3test(sig-hold-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_hold>)
v3test(sig-ign-signalfd stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_ign> signalfd)
# A blocked process-wide signal is rerouted to one thread, not to each (#61).
add_executable(reroute_once reroute_once.c)
target_link_libraries(reroute_once PRIVATE pthread)
v3test(reroute-once stdout-has "count 100 of 100" exit 0 -- ${RUN} -- $<TARGET_FILE:reroute_once>)
v3test(reroute-once-native stdout-has "count 100 of 100" exit 0 -- $<TARGET_FILE:reroute_once>)
v3test(reroute-once-nowait stdout-has "count 100 of 100" exit 0 -- ${RUN} -- $<TARGET_FILE:reroute_once> 10 nowait)
v3test(reroute-once-nowait-native stdout-has "count 100 of 100" exit 0 -- $<TARGET_FILE:reroute_once> 10 nowait)
add_executable(sig_pile sig_pile.c)
target_link_libraries(sig_pile PRIVATE pthread)
foreach(c 48 40)
  v3test(sig-pile-${c} stdout-has "count 200 of 200" exit 0 -- ${RUN} -- $<TARGET_FILE:sig_pile> ${c} 200)
  v3test(sig-pile-${c}-native stdout-has "count 200 of 200" exit 0 -- $<TARGET_FILE:sig_pile> ${c} 200)
  v3test(sig-pile-${c}-hold stdout-has "count 200 of 200" exit 0 -- ${RUN} -- $<TARGET_FILE:sig_pile> ${c} 200 hold)
  v3test(sig-pile-${c}-hold-native stdout-has "count 200 of 200" exit 0 -- $<TARGET_FILE:sig_pile> ${c} 200 hold)
endforeach()
add_executable(sig_toggle sig_toggle.c)
target_link_libraries(sig_toggle PRIVATE pthread)
v3test(sig-toggle stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_toggle> 3)
v3test(sig-toggle-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_toggle> 3)
add_executable(sig_sfdclose sig_sfdclose.c)
target_link_libraries(sig_sfdclose PRIVATE pthread)
v3test(sig-sfdclose stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_sfdclose>)
v3test(sig-sfdclose-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_sfdclose>)
# A signal sent while the thread sets up a wait with its own mask ends the wait (the syscall-entry window, #58, #63).
add_executable(sig_suspend sig_suspend.c)
target_link_libraries(sig_suspend PRIVATE pthread)
foreach(w sigsuspend ppoll pselect epoll_pwait)
  v3test(sig-suspend-${w} stdout-has "${w} ok" exit 0 -- ${RUN} -- $<TARGET_FILE:sig_suspend> ${w})
  v3test(sig-suspend-${w}-native stdout-has "${w} ok" exit 0 -- $<TARGET_FILE:sig_suspend> ${w})
endforeach()
# The same window at natural width: five sleepers (futex, nanosleep, a pipe read, ppoll, sigsuspend), signals from a native
# sender; a wait over 1 s for an ack is a hang. It is a latency test: only widened lab arms discriminate (docs/plan.md).
add_executable(syswin syswin.c)
target_link_libraries(syswin PRIVATE pthread)
v3test(syswin stdout-has PASS exit 0 -- sh ${CMAKE_CURRENT_SOURCE_DIR}/syswin.sh $<TARGET_FILE:syswin> 400 ${RUN} --)
v3test(syswin-native stdout-has PASS exit 0 -- sh ${CMAKE_CURRENT_SOURCE_DIR}/syswin.sh $<TARGET_FILE:syswin> 400)
set_tests_properties(syswin syswin-native PROPERTIES TIMEOUT 120)
# SIGCHLD's SA_NOCLDSTOP and SA_NOCLDWAIT reach the kernel (#49).
add_executable(sig_chld sig_chld.c)
v3test(sig-chld stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_chld>)
v3test(sig-chld-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_chld>)
# vfork-like syscalls that fail: the lock DynamoRIO takes for a vfork child must be given back without one.
add_executable(vfork_fail vfork_fail.c)
target_link_libraries(vfork_fail PRIVATE pthread)
v3test(vfork-fail stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:vfork_fail>)
v3test(vfork-fail-native stdout-has PASS exit 0 -- $<TARGET_FILE:vfork_fail>)
set_tests_properties(vfork-fail vfork-fail-native PROPERTIES TIMEOUT 60)

# clone3 with CLONE_CLEAR_SIGHAND, as glibc's posix_spawn uses it; the native run shows the test's expectations hold.
foreach(k dyn static spie)
  v3test(clone3-${k} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:clone3_${k}>)
endforeach()
v3test(clone3-native stdout-has PASS exit 0 -- $<TARGET_FILE:clone3_static>)
if(MUSL_GCC)
  foreach(k mdyn mstatic)
    v3test(clone3-${k} stdout-has PASS exit 0 -- ${RUN} -- ${M}/clone3_${k})
  endforeach()
endif()

# Children exit while threads churn: a signal delivered at a safe spot left a stale synch permission, and a fork's synch
# then stalled on an exiting thread and the child inherited its count (docs/plan.md).
add_executable(sigchld_exit sigchld_exit.c)
target_link_libraries(sigchld_exit PRIVATE pthread)
foreach(m fork vfork)
  v3test(sigchld-exit-${m} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sigchld_exit> 300 ${m})
  set_tests_properties(sigchld-exit-${m} PROPERTIES TIMEOUT 120)
endforeach()
v3test(sigchld-exit-native stdout-has PASS exit 0 -- $<TARGET_FILE:sigchld_exit> 300)

# A signal the app ignores: the kernel drops it as natively (no EINTR, kept ignored across execve, kept pending while
# blocked), and a storm of it does not starve the thread it is sent to (docs/plan.md).
add_executable(sig_ign sig_ign.c)
target_link_libraries(sig_ign PRIVATE pthread)
v3test(sig-ign stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_ign>)
v3test(sig-ign-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_ign> signalfd)
add_executable(ign_storm ign_storm.c)
target_link_libraries(ign_storm PRIVATE pthread)
v3test(ign-storm stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:ign_storm>)
set_tests_properties(ign-storm PROPERTIES TIMEOUT 60)
# A child's SIGCHLD at its default must not end a blocking syscall; one whose timeout a restart would not keep ends
# within it (docs/plan.md).
add_executable(sig_eintr sig_eintr.c)
target_link_libraries(sig_eintr PRIVATE pthread)
v3test(sig-eintr stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:sig_eintr>)
v3test(sig-eintr-native stdout-has PASS exit 0 -- $<TARGET_FILE:sig_eintr>)
# Process-wide 48s that every thread blocks (#71): a sigtimedwait in another thread takes them while main sits in pthread_join;
# a pipe read() or accept() in main is not ended by them; the app's handler signal still ends a sigtimedwait with EINTR.
add_executable(join_wait join_wait.c)
target_link_libraries(join_wait PRIVATE pthread)
v3test(join-wait stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:join_wait>)
v3test(join-wait-native stdout-has PASS exit 0 -- $<TARGET_FILE:join_wait>)
add_executable(held_intr held_intr.c)
target_link_libraries(held_intr PRIVATE pthread)
foreach(m read accept)
  v3test(held-intr-${m} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:held_intr> ${m})
  v3test(held-intr-${m}-native stdout-has PASS exit 0 -- $<TARGET_FILE:held_intr> ${m})
endforeach()
add_executable(wait_intr wait_intr.c)
target_link_libraries(wait_intr PRIVATE pthread)
foreach(m plain restart)
  v3test(wait-intr-${m} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:wait_intr> ${m})
  v3test(wait-intr-${m}-native stdout-has PASS exit 0 -- $<TARGET_FILE:wait_intr> ${m})
endforeach()
set_tests_properties(join-wait join-wait-native held-intr-read held-intr-read-native held-intr-accept held-intr-accept-native
                     wait-intr-plain wait-intr-plain-native wait-intr-restart wait-intr-restart-native PROPERTIES TIMEOUT 120)
# A handled SIGUSR1 against a SIGCHLD storm ends sigsuspend, pause and nanosleep with EINTR once, with and without SA_RESTART
# (the kernel restarts none of them after a handler): #72's window before our restarted syscall is re-entered, #74's SA_RESTART frame.
add_executable(restartwin restartwin.c)
target_link_libraries(restartwin PRIVATE pthread)
foreach(m susp susp-r pause pause-r sleep sleep-r)
  v3test(restartwin-${m} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:restartwin> ${m} 40)
  v3test(restartwin-${m}-native stdout-has PASS exit 0 -- $<TARGET_FILE:restartwin> ${m} 40)
  set_tests_properties(restartwin-${m} restartwin-${m}-native PROPERTIES TIMEOUT 120)
endforeach()
# An SA_RESTART pipe read against a storm of SIGALRM that every thread blocks (staged instances) returns the byte, not EINTR (#73).
# forcewin has more modes and a lab hook (DR_FORCE_RESTART_SIG, lab forks only); without the hook this is a storm test.
add_executable(forcewin forcewin.c)
target_link_libraries(forcewin PRIVATE pthread)
v3test(forcewin-read-r stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:forcewin> read-r 20)
v3test(forcewin-read-r-native stdout-has PASS exit 0 -- $<TARGET_FILE:forcewin> read-r 20)
set_tests_properties(forcewin-read-r forcewin-read-r-native PROPERTIES TIMEOUT 120)
# A rerouted SIGALRM (the kernel picks a thread that blocks it, DR passes it to the one that does not) must not end main's pipe
# read with EINTR: natively the signal never touches that thread's syscall (#75).
add_executable(reroute_eintr reroute_eintr.c)
target_link_libraries(reroute_eintr PRIVATE pthread)
v3test(reroute-eintr stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:reroute_eintr> 20)
v3test(reroute-eintr-native stdout-has PASS exit 0 -- $<TARGET_FILE:reroute_eintr> 20)
set_tests_properties(reroute-eintr reroute-eintr-native PROPERTIES TIMEOUT 120)
# A thread-directed queued signal (pthread_sigqueue) is never the process's (#77): it stays pending for its thread
# (reroute-td: 48 is ours, 10 and 35 are held by the kernel), and the tag DR puts in its siginfo never reaches the app (tag-leak).
add_executable(reroute_td reroute_td.c)
target_link_libraries(reroute_td PRIVATE pthread)
add_executable(tag_leak tag_leak.c)
target_link_libraries(tag_leak PRIVATE pthread)
foreach(sig 48 10 35)
  v3test(reroute-td-${sig} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:reroute_td> ${sig})
  v3test(reroute-td-${sig}-native stdout-has PASS exit 0 -- $<TARGET_FILE:reroute_td> ${sig})
  set_tests_properties(reroute-td-${sig} reroute-td-${sig}-native PROPERTIES TIMEOUT 60)
endforeach()
v3test(tag-leak stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:tag_leak>)
v3test(tag-leak-native stdout-has PASS exit 0 -- $<TARGET_FILE:tag_leak>)
set_tests_properties(tag-leak tag-leak-native PROPERTIES TIMEOUT 60)
# The app's held 48s are capped at RLIMIT_SIGPENDING (#76): a 3 s flood of thread-directed 48s at a thread that blocks it must stay
# under 256 MB plus 4 KB per allowed signal (1.5-1.9 GB on the old pin), here with the limit at 1,000. The flood variants (mask, jmp)
# are not registered: on the runners the old pin is killed at 60 s, and this one still is half the time on DynamoRIO alone
# (plan.md, "The pin moved on to ef7c4f0f").
find_program(PRLIMIT prlimit)
if(PRLIMIT)
  add_executable(hold48 hold48.c)
  target_link_libraries(hold48 PRIVATE pthread)
  v3test(hold48-pile stdout-has PASS exit 0 -- ${PRLIMIT} --sigpending=1000 ${RUN} -- $<TARGET_FILE:hold48> pile)
  v3test(hold48-pile-native stdout-has PASS exit 0 -- ${PRLIMIT} --sigpending=1000 $<TARGET_FILE:hold48> pile)
  set_tests_properties(hold48-pile hold48-pile-native PROPERTIES TIMEOUT 60)
endif()
# One SIGTERM or SIGINT from another process to a vfork child or to its process group, and SIGKILL to the group:
# native's status, never 89.
add_executable(vfork_outside vfork_outside.c)
add_test(NAME vfork-outside COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/vfork_outside.sh" ${RUN} $<TARGET_FILE:vfork_outside> 3)
set_tests_properties(vfork-outside PROPERTIES TIMEOUT 300)

# close_range up to INT_MAX or ~0U (CPython's close_fds, closefrom()): DynamoRIO visited every fd in the range.
add_executable(close_range close_range.c)
v3test(close-range stdout-has "PASS exec" exit 0 -- ${RUN} -- $<TARGET_FILE:close_range>)
set_tests_properties(close-range PROPERTIES TIMEOUT 30)
v3test(close-range-native stdout-has "PASS exec" exit 0 -- $<TARGET_FILE:close_range>)

add_executable(swapper swapper.c)
add_test(NAME exec-identity COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/exec_identity.sh" ${INST}/bin/v3compat-run ${B})
add_test(NAME launcher-failures COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/launcher.sh" ${INST} $<TARGET_FILE:hello_dyn> ${B})
add_test(NAME setuid COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/setuid.sh" ${INST} ${B})
add_test(NAME docker COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/docker.sh" ${INST} ${B})
set_tests_properties(setuid docker PROPERTIES SKIP_RETURN_CODE 77 TIMEOUT 600)
set_tests_properties(launcher-failures PROPERTIES TIMEOUT 120)

# Flags across block entry, where DynamoRIO's flag table overstates writes.
v3test(flags-preserved stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:flagrepro>)
# What a fault or a flag reader sees of the application's state, whatever the expansion kind.
v3test(fault-state stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:fault_state>)
v3test(flags-kept stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:flags_kept>)
v3test(misc-forms stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:misc_forms>)
# Everything but the destination survives a frame helper's call; helpers only sends the inline forms there too.
v3test(lean-call stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:lean_call>)
v3test(lean-call-helpers stdout-has PASS exit 0 -- env V3COMPAT_HELPERS_ONLY=1 ${RUN} -- $<TARGET_FILE:lean_call>)
v3test(lean-call-native stdout-has PASS exit 0 -- $<TARGET_FILE:lean_call>)
# rorx, andn, mulx, movbe against a C model, inline and as helpers (V3COMPAT_HELPERS_ONLY); native checks the model.
v3test(bmi-inline stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:bmi_inline>)
v3test(bmi-helpers stdout-has PASS exit 0 -- env V3COMPAT_HELPERS_ONLY=1 ${RUN} -- $<TARGET_FILE:bmi_inline>)
v3test(bmi-native stdout-has PASS exit 0 -- $<TARGET_FILE:bmi_inline>)
set_tests_properties(bmi-inline bmi-helpers bmi-native PROPERTIES TIMEOUT 120)
# Inline and substituted vector forms against the same operation on xmm halves (AVX1) and C models.
v3test(vec-inline stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:vec_inline>)
v3test(vec-helpers stdout-has PASS exit 0 -- env V3COMPAT_HELPERS_ONLY=1 ${RUN} -- $<TARGET_FILE:vec_inline>)
v3test(vec-native stdout-has PASS exit 0 -- $<TARGET_FILE:vec_inline>)
# The scalar FMA forms' inline fast path against silicon: operands at every guard boundary, MXCSR varied, results,
# upper halves and MXCSR compared with a native run; a faulting memory source with every register checked.
add_test(NAME fma-inline COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/fma_inline.sh" ${RUN} $<TARGET_FILE:fma_inline> inline)
add_test(NAME fma-inline-helpers COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/fma_inline.sh" ${RUN} $<TARGET_FILE:fma_inline> helpers)
add_test(NAME fma-inline-fault COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/fma_inline.sh" ${RUN} $<TARGET_FILE:fma_inline> segv)
add_test(NAME fma-inline-fpe COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/fma_inline.sh" ${RUN} $<TARGET_FILE:fma_inline> fpe)
set_tests_properties(fma-inline fma-inline-helpers fma-inline-fault fma-inline-fpe PROPERTIES TIMEOUT 300 SKIP_RETURN_CODE 77)
v3test(cross-inline stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:cross_inline>)
v3test(cross-helpers stdout-has PASS exit 0 -- env V3COMPAT_HELPERS_ONLY=1 ${RUN} -- $<TARGET_FILE:cross_inline>)
v3test(cross-native stdout-has PASS exit 0 -- $<TARGET_FILE:cross_inline>)
set_tests_properties(vec-inline vec-helpers vec-native PROPERTIES TIMEOUT 300)
# An emulated instruction that is the last of its block runs once.
v3test(block-end stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:block_end>)
v3test(block-end-helpers stdout-has PASS exit 0 -- env V3COMPAT_HELPERS_ONLY=1 ${RUN} -- $<TARGET_FILE:block_end>)
v3test(block-end-native stdout-has PASS exit 0 -- $<TARGET_FILE:block_end>)
v3test(block-end-kio stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:block_end> kio 20)
v3test(block-end-kio-native stdout-has PASS exit 0 -- $<TARGET_FILE:block_end> kio 5)
# Random sequences in RWX memory against native: with DynamoRIO's defaults (write-protected, then sandboxed once a
# block writes its own page) and every block sandboxed (-sandbox_writable), inline and helpers only.
foreach(m default sandbox helpers helpers-default)
  set(_e "")
  set(_o "")
  if(m MATCHES "^helpers")
    set(_e env V3COMPAT_HELPERS_ONLY=1)
  endif()
  if(m STREQUAL sandbox OR m STREQUAL helpers)
    set(_o -sandbox_writable)
  endif()
  add_test(NAME seq-rwx-${m} COMMAND ${_e} sh "${CMAKE_CURRENT_SOURCE_DIR}/seq_rwx.sh" ${RUN} $<TARGET_FILE:seq_rwx> 1 300 ${_o})
  set_tests_properties(seq-rwx-${m} PROPERTIES TIMEOUT 300 WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
endforeach()
# The AVX2 gathers against a C model: faults mid-gather and restart, masked-off elements, every width, base register,
# 0x67 and fs. Native needs AVX2 and checks the model.
v3test(gather stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:gather>)
v3test(gather-native stdout-has PASS exit 0 -- $<TARGET_FILE:gather>)
set_tests_properties(gather gather-native PROPERTIES TIMEOUT 600)
# MAP_32BIT below a low (non-PIE) app: the kernel looks only in [1G,2G), which DynamoRIO's code reservation covers
# in some runs. -vm_base puts it over all of that every run.
v3test(map32 stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:map32>)
v3test(map32-covered stdout-has PASS exit 0 -- env "V3COMPAT_DR_OPTS=-vm_base 0x40000000 -vm_max_offset 0x10000"
       ${RUN} -- $<TARGET_FILE:map32>)
# Thread-local (%fs:) memory operands of expanded forms, against a C model; native checks the model.
v3test(fs-operand stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:fs_operand>)
v3test(fs-operand-native stdout-has PASS exit 0 -- $<TARGET_FILE:fs_operand>)
# Every expanded memory form with fs: and gs: operands in each addressing shape: fault state, restart, result.
v3test(seg-operand stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:seg_operand>)
v3test(seg-operand-native stdout-has PASS exit 0 -- $<TARGET_FILE:seg_operand>)
add_test(NAME seg-coverage COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/seg_coverage.sh")
# Threads with different fs bases, concurrently.
v3test(seg-threads stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:seg_threads>)
v3test(seg-threads-native stdout-has PASS exit 0 -- $<TARGET_FILE:seg_threads>)
set_tests_properties(seg-operand seg-operand-native seg-threads seg-threads-native PROPERTIES TIMEOUT 300)
# lzcnt in code the client sees late: a dlopen'd library, and a static program after exec.
v3test(lzcnt-dlopen stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:lzcnt_dyn> dl $<TARGET_FILE:lzlib>)
v3test(lzcnt-static-exec stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:lzcnt_dyn> exec $<TARGET_FILE:lzcnt_static>)
add_test(NAME client-stats COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/stats.sh" ${RUN} $<TARGET_FILE:avx2prog> $<TARGET_FILE:hello_dyn>)
# V3COMPAT_DR_OPTS=-enable_traces turns traces on (the launcher defaults to -disable_traces).
add_test(NAME traces-option COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/traces.sh" ${RUN} $<TARGET_FILE:regstress> 2 1 sig)
# The translation cache fails closed (docs/translation-cache.md): two builds of one library, swapped and patched.
add_executable(pcache_main pcache_main.c)
target_link_libraries(pcache_main PRIVATE ${CMAKE_DL_LIBS})
add_library(pcache_lib SHARED pcache_lib.c)
add_library(pcache_lib_b SHARED pcache_lib.c)
target_compile_definitions(pcache_lib_b PRIVATE PCACHE_EXTRA=5)
add_test(NAME pcache-fail-closed COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/pcache.sh" ${RUN} $<TARGET_FILE:pcache_main>
  $<TARGET_FILE:pcache_lib> $<TARGET_FILE:pcache_lib_b> "${CMAKE_CURRENT_SOURCE_DIR}/pcache_tool.py")
set_tests_properties(pcache-fail-closed PROPERTIES TIMEOUT 300)
set_tests_properties(hello-dynamic hello-static exit-code sigterm maps-has-dynamorio
  exec-child-has-dynamorio native-bypass flags-preserved client-stats fault-state flags-kept misc-forms
  lzcnt-dlopen lzcnt-static-exec PROPERTIES TIMEOUT 120)

# ADR 0008: off the audited list exits 86, on it runs, whatever this CPU would do with it.
foreach(f xop-bextr-imm vaesenc-ymm vpclmulqdq-ymm rdgsbase wrgsbase rdfsbase tpause umonitor adcx adox
          sha1rnds4 clflushopt clwb rdpid rdseed xsavec movdiri gf2p8mulb kmovw vzeroupper-w1 vmmcall cmpccxadd jz-66 pause-rexb
          andn-fs-addr32 andn-gs-addr32 andn-fs-rip andn-gs-rip)
  v3test(refused-${f} exit 86 -- ${RUN} -- $<TARGET_FILE:refuse_forms> ${f})
  set_tests_properties(refused-${f} PROPERTIES TIMEOUT 120)
endforeach()
# A refused form behind a store into its own block still exits 86: sandboxed from the start, and once written (DR's default).
foreach(m default sandbox)
  set(_o "")
  if(m STREQUAL sandbox)
    set(_o "V3COMPAT_DR_OPTS=-sandbox_writable")
  endif()
  v3test(refused-selfmod-${m} exit 86 -- env ${_o} ${RUN} -- $<TARGET_FILE:refuse_forms> selfmod-rdpid)
  set_tests_properties(refused-selfmod-${m} PROPERTIES TIMEOUT 120)
endforeach()
foreach(f pause rep-ret-next endbr64 prefetchw popcnt crc32 aesenc vcvtph2ps rdrand not-executed)
  v3test(listed-${f} stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:refuse_forms> ${f})
  set_tests_properties(listed-${f} PROPERTIES TIMEOUT 120)
endforeach()
# Approximating forms the list admits (policy kind approx): within the documented or stated error, specials included.
v3test(approx-forms stdout-has PASS exit 0 -- ${RUN} -- $<TARGET_FILE:approx>)
set_tests_properties(approx-forms PROPERTIES TIMEOUT 300)
v3test(cpuid-hides-xsavec stdout-has xsave-extras=0 exit 0 -- ${RUN} -- $<TARGET_FILE:refuse_forms> cpuid-xsavec)
v3test(cpuid-hides-fsgsbase stdout-has fsgsbase=0 exit 0 -- ${RUN} -- $<TARGET_FILE:refuse_forms> cpuid-fsgsbase)

# The list: evidence and generated files agree, DR decodes every row to its key, and this CPU matches the
# Ivy Bridge results on every tested row. allow_probe.tsv is CI's artifact, the AVX2 evidence (regen.sh).
set(_A "${CMAKE_CURRENT_SOURCE_DIR}/allow")
add_executable(allow_probe "${_A}/probe.c" "${_A}/probe_stub.S")
target_compile_options(allow_probe PRIVATE -fno-stack-protector -O1 -U_FORTIFY_SOURCE)
target_link_options(allow_probe PRIVATE -static)
add_test(NAME allowlist-check COMMAND sh -c "gzip -dc '${_A}/evidence/rows.tsv.gz' > rows.tsv && $<TARGET_FILE:allow_dkey> < rows.tsv > keys.tsv && python3 '${_A}/gen.py' sweep $<TARGET_FILE:allow_probe> rows.tsv allow_probe.tsv && python3 '${_A}/gen.py' check allow_probe.tsv keys.tsv")
set_tests_properties(allowlist-check PROPERTIES TIMEOUT 300)
add_test(NAME allowlist-lookup COMMAND $<TARGET_FILE:allow_lookup>)
set_tests_properties(allowlist-lookup PROPERTIES PASS_REGULAR_EXPRESSION "PASS")
add_test(NAME allow-probe-isolation COMMAND sh "${_A}/isolation.sh" $<TARGET_FILE:allow_probe>)

# The client's archive must stay plain AVX1 with no libc: the CI CPU would run anything.
add_test(NAME helpers-guard COMMAND sh "${AVXEMU_SRC}/test/check-helpers-lib.sh" $<TARGET_FILE:avxemu_helpers>)
# emulated-iforms.txt is regen.sh's output for the pinned avxemu's manifest: a pin bump must regenerate it.
add_test(NAME emulated-iforms COMMAND sh -c "sh '${_A}/iforms.sh' '${AVXEMU_SRC}/test/spec/manifest.tsv' | diff - '${_A}/emulated-iforms.txt'")

option(V3COMPAT_SEMANTIC "Add the opt-in semantic suite test (avxemu's instruction-form cases)" OFF)
option(V3COMPAT_SEMANTIC_FULL "With V3COMPAT_SEMANTIC: also add semantic-hw-full tests (all imm8 values; label semantic-full)" OFF)
if(V3COMPAT_SEMANTIC)
  add_subdirectory(sem)
endif()

# Threads starting and ending, or failing to start at a thread limit, while the process exits: it must end promptly.
add_executable(thread_exit thread_exit.c)
target_link_libraries(thread_exit PRIVATE pthread)
v3test(thread-exit exit 3 -- ${RUN} -- $<TARGET_FILE:thread_exit> 64 300)
v3test(thread-exit-nproc exit 3 -- ${RUN} -- $<TARGET_FILE:thread_exit> 64 300 nproc)
v3test(thread-exit-native exit 3 -- $<TARGET_FILE:thread_exit> 64 300 nproc)
set_tests_properties(thread-exit thread-exit-nproc PROPERTIES TIMEOUT 30)
# A thread dying of a fault while threads start (pre), or 20 ms after main's _exit(3) (post): the process ends with the
# fault's signal, or with 3 (the fork's exit fix, docs/plan.md).
add_executable(exit_fault exit_fault.c)
target_link_libraries(exit_fault PRIVATE pthread)
foreach(k segv:11 abrt:6 bus:7 ill:4 fpe:8 ksegv:11)
  string(REPLACE ":" ";" kv ${k})
  list(GET kv 0 kn)
  list(GET kv 1 ks)
  v3test(exit-fault-${kn}-pre signal ${ks} -- ${RUN} -- $<TARGET_FILE:exit_fault> 64 300 pre ${kn})
  v3test(exit-fault-${kn}-post exit 3 -- ${RUN} -- $<TARGET_FILE:exit_fault> 64 300 post ${kn})
  set_tests_properties(exit-fault-${kn}-pre exit-fault-${kn}-post PROPERTIES TIMEOUT 30)
endforeach()
