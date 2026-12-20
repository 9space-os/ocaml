(* the systhreads library: threads within a domain, their master lock *)
let () =
  let m = Mutex.create () and c = Condition.create () and n = ref 0 in
  let ts = List.init 8 (fun _ -> Thread.create (fun () ->
    Thread.delay 0.01;
    Mutex.lock m; incr n; Condition.signal c; Mutex.unlock m) ()) in
  Mutex.lock m; while !n < 8 do Condition.wait c m done; Mutex.unlock m;
  List.iter Thread.join ts;
  print_endline "ok threadslib"
