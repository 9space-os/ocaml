(* exceptions, the backtrace, deep recursion (the stack grows: OCaml 5's
   stacks are heap blocks it reallocates), Stack_overflow caught *)
exception Mine of int
let rec deep n = if n = 0 then 0 else 1 + deep (n - 1)
let rec forever n = 1 + forever (n + 1)
let () =
  Printexc.record_backtrace true;
  (try raise (Mine 42) with Mine n -> assert (n = 42));
  (try ignore (List.nth [] 3) with Failure _ | Invalid_argument _ -> ());
  assert (deep 1_000_000 = 1_000_000);
  (match forever 0 with
   | _ -> assert false
   | exception Stack_overflow -> print_endline "Stack_overflow caught");
  (try ignore (1 / (Sys.opaque_identity 0)) with Division_by_zero -> print_endline "Division_by_zero caught");
  print_endline "ok exn"
