#!/usr/bin/env python3
"""Apply BakaSU Manual Hook patches to 4.19 kernel source."""
import sys, os

ROOT = sys.argv[1]

def patch(rel, replacements):
    path = os.path.join(ROOT, rel)
    with open(path, 'r', encoding='utf-8') as f:
        s = f.read()
    for tag, old, new in replacements:
        cnt = s.count(old)
        if cnt != 1:
            raise SystemExit(f"[FAIL] {rel} [{tag}] expected 1 match, got {cnt}")
        s = s.replace(old, new, 1)
    with open(path, 'w', encoding='utf-8') as f:
        f.write(s)
    print(f"[OK] {rel}: {len(replacements)} hunks")

# 1. fs/stat.c
patch('fs/stat.c', [
    ('decl',
     '#include <linux/uaccess.h>\n#include <asm/unistd.h>\n',
     '#include <linux/uaccess.h>\n#include <asm/unistd.h>\n\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '__attribute__((hot))\n'
     'extern int ksu_handle_stat(int *dfd, const char __user **filename_user,\n'
     '\t\t\t\tint *flags);\n'
     'extern void ksu_handle_newfstat_ret(unsigned int *fd, struct stat __user **statbuf_ptr);\n'
     '#if defined(__ARCH_WANT_STAT64) || defined(__ARCH_WANT_COMPAT_STAT64)\n'
     'extern void ksu_handle_fstat64_ret(unsigned long *fd, struct stat64 __user **statbuf_ptr);\n'
     '#endif\n'
     '#endif\n'),
    ('newfstatat',
     'SYSCALL_DEFINE4(newfstatat, int, dfd, const char __user *, filename,\n'
     '\t\tstruct stat __user *, statbuf, int, flag)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error;\n\n'
     '\terror = vfs_fstatat(dfd, filename, &stat, flag);',
     'SYSCALL_DEFINE4(newfstatat, int, dfd, const char __user *, filename,\n'
     '\t\tstruct stat __user *, statbuf, int, flag)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error;\n\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_stat(&dfd, &filename, &flag);\n'
     '#endif\n'
     '\terror = vfs_fstatat(dfd, filename, &stat, flag);'),
    ('newfstat',
     'SYSCALL_DEFINE2(newfstat, unsigned int, fd, struct stat __user *, statbuf)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error = vfs_fstat(fd, &stat);\n\n'
     '\tif (!error)\n'
     '\t\terror = cp_new_stat(&stat, statbuf);\n\n'
     '\treturn error;\n'
     '}',
     'SYSCALL_DEFINE2(newfstat, unsigned int, fd, struct stat __user *, statbuf)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error = vfs_fstat(fd, &stat);\n\n'
     '\tif (!error)\n'
     '\t\terror = cp_new_stat(&stat, statbuf);\n\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_newfstat_ret(&fd, &statbuf);\n'
     '#endif\n'
     '\treturn error;\n'
     '}'),
    ('fstat64',
     'SYSCALL_DEFINE2(fstat64, unsigned long, fd, struct stat64 __user *, statbuf)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error = vfs_fstat(fd, &stat);\n\n'
     '\tif (!error)\n'
     '\t\terror = cp_new_stat64(&stat, statbuf);\n\n'
     '\treturn error;\n'
     '}',
     'SYSCALL_DEFINE2(fstat64, unsigned long, fd, struct stat64 __user *, statbuf)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error = vfs_fstat(fd, &stat);\n\n'
     '\tif (!error)\n'
     '\t\terror = cp_new_stat64(&stat, statbuf);\n\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_fstat64_ret(&fd, &statbuf);\n'
     '#endif\n'
     '\treturn error;\n'
     '}'),
    ('fstatat64',
     'SYSCALL_DEFINE4(fstatat64, int, dfd, const char __user *, filename,\n'
     '\t\tstruct stat64 __user *, statbuf, int, flag)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error;\n\n'
     '\terror = vfs_fstatat(dfd, filename, &stat, flag);',
     'SYSCALL_DEFINE4(fstatat64, int, dfd, const char __user *, filename,\n'
     '\t\tstruct stat64 __user *, statbuf, int, flag)\n'
     '{\n'
     '\tstruct kstat stat;\n'
     '\tint error;\n\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_stat(&dfd, &filename, &flag);\n'
     '#endif\n'
     '\terror = vfs_fstatat(dfd, filename, &stat, flag);'),
])

# 2. fs/exec.c  (3.14+ recommended: hook __do_execve_file which is the real body of do_execveat_common)
patch('fs/exec.c', [
    ('decl',
     'static int exec_binprm(struct linux_binprm *bprm)\n',
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '__attribute__((hot))\n'
     'extern int ksu_handle_execveat(int *fd, struct filename **filename_ptr,\n'
     '\t\t\t\tvoid *argv, void *envp, int *flags);\n'
     '__attribute__((hot))\n'
     'extern int ksu_handle_post_execveat(int *fd, struct filename **filename_ptr,\n'
     '\t\t\t\tvoid *argv, void *envp, int *flags, int *retval);\n'
     '#endif\n\n'
     'static int exec_binprm(struct linux_binprm *bprm)\n'),
    ('pre',
     '\tstruct files_struct *displaced;\n'
     '\tint retval;\n\n'
     '\tif (IS_ERR(filename))\n'
     '\t\treturn PTR_ERR(filename);\n',
     '\tstruct files_struct *displaced;\n'
     '\tint retval;\n\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_execveat(&fd, &filename, &argv, &envp, &flags);\n'
     '#endif\n'
     '\tif (IS_ERR(filename))\n'
     '\t\treturn PTR_ERR(filename);\n'),
    ('post',
     'out_ret:\n'
     '\tif (filename)\n'
     '\t\tputname(filename);\n'
     '\treturn retval;\n'
     '}\n\n'
     'static int do_execveat_common(',
     'out_ret:\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_post_execveat(&fd, &filename, &argv, &envp, &flags, &retval);\n'
     '#endif\n'
     '\tif (filename)\n'
     '\t\tputname(filename);\n'
     '\treturn retval;\n'
     '}\n\n'
     'static int do_execveat_common('),
])

# 3. fs/open.c
patch('fs/open.c', [
    ('faccessat',
     'SYSCALL_DEFINE3(faccessat, int, dfd, const char __user *, filename, int, mode)\n'
     '{\n'
     '\treturn do_faccessat(dfd, filename, mode);\n'
     '}',
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '__attribute__((hot))\n'
     'extern int ksu_handle_faccessat(int *dfd, const char __user **filename_user,\n'
     '\t\t\t\tint *mode, int *flags);\n'
     '#endif\n\n'
     'SYSCALL_DEFINE3(faccessat, int, dfd, const char __user *, filename, int, mode)\n'
     '{\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_faccessat(&dfd, &filename, &mode, NULL);\n'
     '#endif\n'
     '\treturn do_faccessat(dfd, filename, mode);\n'
     '}'),
])

# 4. kernel/reboot.c
patch('kernel/reboot.c', [
    ('reboot',
     'SYSCALL_DEFINE4(reboot, int, magic1, int, magic2, unsigned int, cmd,\n'
     '\t\tvoid __user *, arg)\n'
     '{\n'
     '\tstruct pid_namespace *pid_ns = task_active_pid_ns(current);\n'
     '\tchar buffer[256];\n'
     '\tint ret = 0;\n',
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     'extern int ksu_handle_sys_reboot(int magic1, int magic2, unsigned int cmd, void __user **arg);\n'
     '#endif\n\n'
     'SYSCALL_DEFINE4(reboot, int, magic1, int, magic2, unsigned int, cmd,\n'
     '\t\tvoid __user *, arg)\n'
     '{\n'
     '\tstruct pid_namespace *pid_ns = task_active_pid_ns(current);\n'
     '\tchar buffer[256];\n'
     '\tint ret = 0;\n\n'
     '#ifdef CONFIG_KSU_MANUAL_HOOK\n'
     '\tksu_handle_sys_reboot(magic1, magic2, cmd, &arg);\n'
     '#endif\n'),
])

print("All BakaSU manual hooks applied.")
