(* a signal while OCaml code runs on a fiber's small stack: the note's
   frame goes to the signal stack (notestack(2)), the handler runs at the
   next poll *)
let () =
  let n = ref 0 in
  Sys.set_signal Sys.sigusr1 (Sys.Signal_handle (fun _ -> incr n));
  let pid = Unix.getpid () in
  let rec work k acc = if k = 0 then acc else work (k - 1) (acc + k land 3) in
  for _ = 1 to 50 do
    Unix.kill pid Sys.sigusr1;
    ignore (Sys.opaque_identity (work 100_000 0))
  done;
  (* in a domain too: its own signal stack *)
  let d = Domain.spawn (fun () ->
    for _ = 1 to 20 do Unix.kill pid Sys.sigusr1; ignore (work 100_000 0) done) in
  Domain.join d;
  Unix.sleepf 0.2;
  Printf.printf "%d signals handled\n" !n;
  assert (!n > 0);
  print_endline "ok signals"
