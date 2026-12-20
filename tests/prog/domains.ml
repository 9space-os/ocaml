(* domains: procs sharing memory (APE's pthreads), each with its minor
   heap, its signal stack (sigaltstack: notestack(2)); atomics, a mutex,
   a condition *)
let () =
  let n = 4 in
  let counter = Atomic.make 0 in
  let m = Mutex.create () and total = ref 0 in
  let ds = List.init n (fun d ->
    Domain.spawn (fun () ->
      let s = ref 0 in
      for i = 1 to 1_000_000 do s := !s + (i land 7); Atomic.incr counter done;
      let l = List.init 100_000 (fun i -> i * d) in
      Mutex.lock m; total := !total + List.length l; Mutex.unlock m;
      !s)) in
  let sums = List.map Domain.join ds in
  assert (Atomic.get counter = n * 1_000_000);
  assert (!total = n * 100_000);
  List.iter (fun s -> assert (s = List.hd sums)) sums;
  Printf.printf "%d domains, counter %d\n" n (Atomic.get counter);
  print_endline "ok domains"
