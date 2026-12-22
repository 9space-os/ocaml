(* The parser generator's test input: ocamlyacc turns it into arith.ml and
   arith.mli (module Arith) with the entry function
   main : (Lexing.lexbuf -> token) -> Lexing.lexbuf -> Exprs.expr taking a
   lexer function. ocamlyacc (unlike classic yacc) needs an explicit %start
   and a %type for the start symbol; the token type is generated from the
   %token declarations (the header must not redefine it); the %type refers to
   the Exprs module's type, so the generated .mli resolves it from the search
   path (as the compiler's own parser.mly does with Parsetree types). The
   entry rule ends with the EOF token, which the lexer returns at the end
   (the way the compiler's own toplevel_phrase rule does). %left PLUS sets
   the associativity of the already-declared PLUS (a precedence declaration
   does not add a constructor to the token type; only %token does) and
   resolves the shift/reduce conflict of the binary rule. tests/gens.sh
   compiles and runs it in the guest with the installed ocamlyacc. *)
%{
open Exprs
%}
%token <int> NUM
%token PLUS
%token EOF
%left PLUS
%type <Exprs.expr> main
%type <Exprs.expr> e
%start main
%%
main:
  e EOF { $1 }
e:
  NUM       { N $1 }
| e PLUS e  { Add ($1, $3) }
%%
