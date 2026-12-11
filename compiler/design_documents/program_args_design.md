# Program arguments: `program_args`

Status: accepted; spec text in §5.4.1 of `silica-specification.md` (signature also in §22.8), error E2244 in
`silica-specification.md` §1.6. Implemented on all five targets (2026-12-09); trials pass on macOS and STM32-L476RG,
not yet run on Linux x86-64, Linux AArch64 or ESP32-S3.

## Decisions taken

| Question | Decision |
| --- | --- |
| How does the program get its arguments? | A builtin, `program_args()`. The signature of `main` is unchanged. |
| What form does the result take? | The whole list, `List[string, mem(normal)]`. There is no count-and-index pair. |
| Is the program name (argv[0]) included? | No. The list holds only the arguments after the program name. |
| Who may call it? | `main` only, in its own body. A function `main` calls and an actor behaviour may not call it (E2244). Actors receive what they need from `main` in messages. |
| How are the argument bytes handled? | Exactly as given, with no UTF-8 check. A `string` may hold any bytes (§4.1.6). |
| Raw targets (ESP32-S3, STM32)? | It compiles and returns the empty list. Arguments built into the image at build time are a separate feature for later. |
| Where does it go in the spec? | Chapter 5, the built-in I/O functions: §5.4.1, under Process Execution. |
| Does the compiler take arguments? | Not in this change. It still reads `./silica.config`. |
| Which targets? | All five in the first delivery. |

## Specification text (as placed in §5.4.1)

### 5.4 Process Execution

#### 5.4.1 Program Arguments

```
program_args() -> List[string, mem(normal)] proc[device_io]
```

Return the arguments the program was started with. Requires the `device_io` effect.

The list holds the arguments in the order they were given, one string for each argument. The program's own
name is not included. Started as `./app build -v`, the program gets `["build", "-v"]`. Started with no
arguments, it gets the empty list.

Each string holds exactly the bytes of its argument as the host passed it. The runtime does not split, join,
expand or decode arguments. Quoting and globbing belong to the shell that started the program. An argument may
be the empty string, and it may contain bytes that are not valid UTF-8 (§4.1.6). The string operations of
§5.3 treat such bytes as they treat them in any other string.

`program_args` is called in the body of `main` itself. It may not be called in another function, including one
that `main` calls, or in an actor's behaviour (E2244). Arguments are input to the program, and the program's
input enters at `main`: `main` passes what an actor needs to that actor in the message that starts its work, so
a reader of `main` sees every place the arguments go. `main` may call `program_args` more than once; each call
returns a new list with the same contents. The list is allocated in `main`'s `normal` memory, like any list
`main` builds. Its strings are not copied: each one refers to the bytes the host passed, which the runtime keeps
unchanged for the whole run, as it keeps string literals. A string sent to an actor is copied like any other
message contents.

A raw target has no host to give arguments, so there `program_args` returns the empty list. One program builds
for every target, and a program meant for a board treats the empty list as "no arguments given".

The example prints each argument on its own line. `print_each` receives the list as an ordinary parameter; it
does not call `program_args` itself.

```silica
fn print_each(args: List[string, mem(normal)]) -> atom {
    case args of {
        []: List[string, mem(normal)] -> :ok;
        [h: string, t: List[string, mem(normal)]] -> {
            sequence proc[device_io]
                _: atom <- println(h);
                o: atom <- print_each(t)
            produces
                pure o
            end
        }
    }
}

fn main() -> int64 {
    sequence proc[device_io]
        args: List[string, mem(normal)] <- program_args();
        _: atom <- print_each(args)
    produces
        pure 0
    end
}
```

The existing `exec_command` text becomes §5.4.2 Command Execution.

## Error code

- E2244 ProgramArgsOutsideMain — `program_args()` is called outside the body of `main`: in another function,
  including one `main` calls, or in a behaviour. The message names the enclosing function:
  (`program_args is called in '<fn>'; only main reads the program's arguments, and passes them on in a message`,
  spec §5.4.1). It is reported at the call by the type checker. The check is lexical: the enclosing function's
  name is `main`. No call graph is walked.

## Deferred

- **Arguments built into the image** for raw targets: agreed as a separate, later feature. They are not part of
  this change.

## Implementation notes

- **Hosted entry.** `main` is entered as a C function: dyld calls it on macOS, `crt1.o` calls it on Linux
  (`docs/examples/idle_actor_capacity/README.md`). So `argc` and `argv` arrive in `x0`/`x1` (AArch64) or
  `rdi`/`rsi` (x86-64). The emitted prologue of `main` stores them in two runtime globals before anything else
  runs. Only `main` reads them, so no locking is involved.
- **`program_args`.** The builtin builds the list in `main`'s memory from those globals, skipping
  `argv[0]`. Each string header points at the argument's own bytes in argv (`strlen` gives its length); the
  bytes are not copied (decided 2026-12-08).
- **Raw targets.** The board runtimes emit `program_args` as the empty list. No startup change is needed.
- **Files touched:** the patterns are the ones `monotonic_time` uses: the signature in
  `type_checker/type_checker_builtin_signatures.silica` plus the E2244 check in `type_checker/`, the `device_io` effect in
  `effect_checker/effect_checker_core.silica`, the lowering in `sir_generator/terms/`, and the prims in each
  `emitter/<target>/terms/prims/` (five targets). Then rebuild the compiler with itself until it reaches a fixed
  point.
- **Trials:** `trials/program_args_addition/`. On hosted targets, cover:
  - no arguments, and several
  - the empty string, and an argument with spaces inside it
  - bytes that are not UTF-8
  - arguments passed on from `main` to an actor in a message

  On raw targets, check that the list is empty. In `error_enforcement_addition`, cover E2244 in a helper that
  `main` calls and in a behaviour, and check that a `main` without `device_io` is rejected by the existing effect
  error.
- **silica-cli:** `silica run <path> -- args…` already passes arguments on, so it needs no change.
