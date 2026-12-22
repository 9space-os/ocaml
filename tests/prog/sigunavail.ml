(* Plan 9 has no equivalent for some signals OCaml names; sigaction then says
   EINVAL, and Sys.signal must say Invalid_argument, not raise a system error.
   SIGKILL is a valid number on Plan 9 but cannot be caught, so it reaches
   sigaction and is refused there; the signals Plan 9 has no number for at all
   (SIGPOLL, SIGURG, ...) are refused before sigaction. Both must be
   Invalid_argument. *)
let () =
  List.iter
    (fun s ->
      try
        Sys.signal s Sys.Signal_ignore;
        prerr_endline "FAIL: Sys.signal accepted an unavailable signal";
        exit 1
      with Invalid_argument _ -> ())
    [Sys.sigkill; Sys.sigpoll; Sys.sigurg; Sys.sigxcpu; Sys.sigxfsz; Sys.sigio];
  print_endline "ok sigunavail"