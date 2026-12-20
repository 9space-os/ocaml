(* Str (regular expressions), Buffer, Hashtbl, Printf, Scanf, float
   formatting (APE's printf), Int64, Bigarray *)
let () =
  let re = Str.regexp "\\([a-z]+\\)=\\([0-9]+\\)" in
  assert (Str.string_match re "abc=123" 0 && Str.matched_group 2 "abc=123" = "123");
  let h = Hashtbl.create 16 in
  for i = 1 to 10000 do Hashtbl.replace h (string_of_int i) i done;
  assert (Hashtbl.find h "777" = 777);
  assert (Printf.sprintf "%.3f %e %g" 3.14159 1e10 0.5 = "3.142 1.000000e+10 0.5");
  assert (Scanf.sscanf "12 ab 3.5" "%d %s %f" (fun a b c -> (a, b, c)) = (12, "ab", 3.5));
  assert (float_of_string "1e-3" = 0.001);
  assert (Int64.(to_string (mul 3_000_000_000L 3L)) = "9000000000");
  let a = Bigarray.Array1.create Bigarray.float64 Bigarray.c_layout 1000 in
  Bigarray.Array1.fill a 2.0;
  assert (a.{999} = 2.0);
  print_endline "ok strlib"
