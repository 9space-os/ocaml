(* the smallest program: output, arguments, exit code *)
let () =
  Printf.printf "hello from OCaml %s on %s (%d-bit)\n" Sys.ocaml_version Sys.os_type Sys.word_size;
  Printf.printf "argv: %s\n" (String.concat " " (Array.to_list Sys.argv));
  print_endline "ok hello"
