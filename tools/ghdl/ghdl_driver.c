// Minimal `ghdl` command built on libghdl (from the pyGHDL wheel), for
// tools/tg68k_verilog.sh when no ghdl binary is installed.
#include <string.h>
int gnat_argc; char **gnat_argv; char **gnat_envp;
extern void libghdl_init(void);
extern void ghdlsynth__register_commands(void);
extern void ghdlverilog__register_commands(void);
extern void ghdllocal__register_commands(void);
extern void ghdlcomp__register_commands(void);
extern void ghdlmain__register_commands(void);
extern void libghdl__set_exec_prefix(const char *, int);
extern void ghdlmain__main(void);
int main(int argc, char **argv, char **envp) {
	gnat_argc = argc; gnat_argv = argv; gnat_envp = envp;
	libghdl_init();
	const char *p = PREFIX;
	libghdl__set_exec_prefix(p, strlen(p));
	ghdlmain__register_commands();
	ghdllocal__register_commands();
	ghdlsynth__register_commands();
	ghdlmain__main();
	return 0;
}
