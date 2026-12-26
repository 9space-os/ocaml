(* Unix.sigwait: a blocked signal is kept until someone waits for it; it comes
   from another process and its handler does not run *)
let () =
  let ran = ref false in
  Sys.set_signal Sys.sigusr1 (Sys.Signal_handle (fun _ -> ran := true));
  ignore (Unix.sigprocmask Unix.SIG_BLOCK [Sys.sigusr1]);
  let me = Unix.getpid () in
  (* pending before the wait *)
  Unix.kill me Sys.sigusr1;
  assert (List.mem Sys.sigusr1 (Unix.sigpending ()));
  assert (Unix.sigwait [Sys.sigusr1] = Sys.sigusr1);
  (* sent during it, by a child *)
  let pid = Unix.fork () in
  if pid = 0 then begin
    Unix.sleepf 0.2;
    Unix.kill me Sys.sigusr1;
    Unix._exit 0
  end;
  assert (Unix.sigwait [Sys.sigusr1] = Sys.sigusr1);
  ignore (Unix.waitpid [] pid);
  assert (not !ran);
  print_endline "ok sigwait"
