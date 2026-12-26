all:
	bison -d -v parser.y
	flex scanner.l
	gcc -Wall -g parser.tab.c lex.yy.c -o parser -lfl
clean:
	rm -f parser parser.tab.c parser.tab.h parser.output lex.yy.c