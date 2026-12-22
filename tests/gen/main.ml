(* main of the lexer test (module Main): runs the generated lexer over a
   string and prints one "word" line per word. tests/gens.sh checks the
   output. *)
let () =
	let b = Lexing.from_string "abc de" in
	let rec go () =
		match Gens.tokens b with
		| Gens.WORD -> print_string "word\n"; go ()
		| Gens.EOF -> ()
	in
	go ()
