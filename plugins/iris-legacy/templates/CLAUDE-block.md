<!-- iris-legacy:begin. Written by /iris-legacy:init, which replaces this block when it runs again; put project notes outside it. -->
## Legacy routines and globals

The IRIS connection, where the code lives and how an edit reaches IRIS are in the iris-dev block.
This block is the legacy pack's.

- After each edit of ObjectScript in __SRC_DIRS__, a hook runs static checks: ascot errors
  anywhere in the source directories (for example callers of a label you renamed), and legacy
  smells your edit **added** to a routine (naked references, `LOCK` without timeout,
  `GOTO LABEL+n`, quitting inside an open transaction, `$ZU`). Fix the errors; avoid adding the
  smells.
- Match the style of the routine you are editing (abbreviated or full commands, dot syntax or
  braces). Change what the task needs; do not reformat or modernise the rest.
- **Before changing the behaviour of a legacy routine, pin its current behaviour with a
  characterization test** and check that it passes against the unchanged code
  (`iris-legacy:characterize` skill). Tests are `%UnitTest.TestCase` subclasses in
  `__TEST_PACKAGE__`; only methods named `Test*` run.
- For routine and global idioms (naked references, `$ORDER`/`$DATA`, `LOCK`, transactions,
  `LABEL+n`), use the `iris-legacy:legacy-routines-globals` skill.
- Older labels take their inputs from local variables: set them in the same `iris_execute` call.
<!--ucaret-->
- Labels that use `U` as the `$PIECE` delimiter expect `U="^"`, which the sign-on code sets: set
  it too.
<!--/ucaret-->

| Need | How |
|---|---|
| Read globals | `iris_global` (not in the `interop` profile, and read-only in `interop,routines`); otherwise `iris_execute` with `$ORDER`/`$DATA`/`$GET`, a few nodes at a time. Do not write or kill application globals unless the task requires it |
| Which labels read, set, kill or lock each global (static, from the code) | the `iris-legacy:map-globals` skill |
| Static checks of all the source directories | the `iris-legacy:lint` skill (ascot errors and legacy smells) |
| A tool misbehaves (false positive, wrong data, hook error that is not your code) | the `iris-legacy:report-upstream` skill: record it with a generic repro; never paste project code into an issue |

### Errors

<!--trap-->
<!--errlog-->
- Code that traps errors with `__ERROR_TRAP__` logs them to the **application error log**,
  global `__ERROR_LOG__` in `__NS__`: `__ERROR_LOG__(day, n, "*STACK", level, ...)`, with the error
  text at `"*STACK", 0, "V", "$ZE"`. List recent errors with `iris_debug` `error_logs`, or with
  `iris_execute`:

  ```objectscript
  set d=$order(__ERROR_LOG__(""),-1) for  { quit:d=""  set n="" for  { set n=$order(__ERROR_LOG__(d,n),-1) quit:n=""  write $zdate(d,3)," #",n,"  ",$get(__ERROR_LOG__(d,n,"*STACK",0,"V","$ZE")),! } set d=$order(__ERROR_LOG__(d),-1) }
  ```

<!--/errlog-->
<!--/trap-->
- An error location `LABEL+n^RTN` counts lines in the compiled `RTN.int`, which drops blank
  lines. `iris_debug` `map_int` with the error text (e.g. `<UNDEFINED>LABEL+2^RTN *X`) returns the
  `.int` line and the `.mac` line it came from. By hand, count from `LABEL` in the `.int`
  (`iris_doc` `RTN.int`), not in the source file.
<!-- iris-legacy:end -->
