(* effect handlers: fibers on stacks of their own, many at once *)
open Effect
open Effect.Deep
type _ Effect.t += Yield : int -> unit Effect.t
let () =
  let got = ref [] in
  let gen n = for i = 1 to n do perform (Yield i) done in
  try_with gen 5 { effc = fun (type a) (e : a Effect.t) ->
    match e with
    | Yield i -> Some (fun (k : (a, _) continuation) -> got := i :: !got; continue k ())
    | _ -> None };
  assert (List.rev !got = [1;2;3;4;5]);
  (* 10000 suspended fibers *)
  let ks : (unit, unit) continuation list ref = ref [] in
  for i = 1 to 10_000 do
    match_with (fun () -> perform (Yield i)) ()
      { retc = (fun () -> ()); exnc = raise;
        effc = fun (type a) (e : a Effect.t) -> match e with
          | Yield _ -> Some (fun (k : (a, unit) continuation) -> ks := (k : (unit, unit) continuation) :: !ks)
          | _ -> None }
  done;
  List.iter (fun k -> continue k ()) !ks;
  Printf.printf "%d fibers resumed\n" (List.length !ks);
  print_endline "ok effects"
