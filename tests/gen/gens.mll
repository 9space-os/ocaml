(* The lexer generator's test input: ocamllex turns it into gens.ml (module
   Gens) with the entry function tokens : Lexing.lexbuf -> token; main.ml
   counts the words. tests/gens.sh runs it in the guest with the installed
   ocamllex. *)
{
type token = WORD | EOF
}
rule tokens = parse
	| [' ' '\t']+ { tokens lexbuf }
	| ['a'-'z']+  { WORD }
	| eof         { EOF }
