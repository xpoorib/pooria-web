/* `pooria-web`: the POORIA toolchain with the framework linked in.
 *
 * Framework commands run the CLI program written in POORIA (cli/Cli.pooria,
 * embedded at build time). Every other command - run, check, test, fmt,
 * build FILE.pooria -o FILE.pbc ... - goes to the unmodified upstream `por`
 * command line. The one routing seam is `build`: with `-o` it is the
 * compiler's, without it is this project's `build [app.pooria] [--out DIR]`.
 */
#include "pw_native.h"
#include "compile.h"

int por_cli_main(int argc, char **argv); /* upstream cli.c, main renamed */
extern const char pw_cli_source[];

static int is_ours(int argc, char **argv) {
  static const char *names[] = {"new", "dev", "start", "export", "routes", "doctor", "help",
                                "--help", "-h", "version", "--version", "dev-error", NULL};
  if (argc < 2) return 1;
  if (strcmp(argv[1], "build") == 0) { /* `build FILE -o OUT` is the compiler's */
    for (int i = 2; i < argc; i++) if (strcmp(argv[i], "-o") == 0) return 0;
    return 1;
  }
  for (int i = 0; names[i]; i++) if (strcmp(argv[1], names[i]) == 0) return 1;
  return 0;
}

static int run_cli(void) {
  CompileSession cs;
  cs_init(&cs);
  char *err = NULL;
  int code = 1;
  Image *im = cs_compile_string(&cs, "pooria-web", pw_cli_source, &err);
  if (!im) diags_print(&cs.errs, stderr);
  else {
    free(err);
    err = NULL;
    VM *vm = vm_create(im, &err);
    if (vm) {
      code = vm_run_program(vm, &err) != 0 ? 1 : vm->exit_requested ? vm->exit_code : 0;
      vm_destroy(vm);
    } else fprintf(stderr, "pooria-web: %s\n", err ? err : "cannot start");
  }
  free(err);
  cs_free(&cs);
  return code;
}

int main(int argc, char **argv) {
  pw_set_args(argc, argv);
  return is_ours(argc, argv) ? run_cli() : por_cli_main(argc, argv);
}
