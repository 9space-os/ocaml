(* main of the parser test (module Arithmain): a hand-written lexer function
   over "1 + 2" feeding the ocamlyacc-generated Arith.main, which prints the
   parsed expression. tests/gens.sh checks the output. *)
open Exprs

let s = "1 + 2"
let pos = ref 0

let next (_ : Lexing.lexbuf) : Arith.token =
	while !pos < String.length s && s.[!pos] = ' ' do incr pos done;
	if !pos >= String.length s then
		Arith.EOF
	else
		match s.[!pos] with
		| '+' -> incr pos; Arith.PLUS
		| c when c >= '0' && c <= '9' ->
			let start = !pos in
			while !pos < String.length s
			      && (let c = s.[!pos] in c >= '0' && c <= '9') do
				incr pos
			done;
			Arith.NUM (int_of_string (String.sub s start (!pos - start)))
		| _ -> failwith "arith test: bad character"

let () =
	match Arith.main next (Lexing.from_string s) with
	| Add (N a, N b) -> Printf.printf "%d+%d\n%!" a b
	| N n -> Printf.printf "%d\n%!" n
	| _ -> failwith "arith test: unexpected parse"
