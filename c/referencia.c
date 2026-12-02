/* referencia.c — a referência do kernel, em C puro.
 *
 *     gcc -O2 -o build/referencia c/referencia.c -lm
 *     ./build/referencia dados/x.bin
 *
 * ## Por que a referência é C, e não Python
 *
 * Porque o POCL — a implementação de OpenCL que roda em CPU nesta máquina —
 * usa a **mesma `libm`** por baixo para `sin` e `cos`. Comparar o kernel
 * OpenCL contra esta referência mede a diferença entre o que o compilador de
 * OpenCL gera e o que o compilador de C gera, com a mesma biblioteca
 * matemática embaixo.
 *
 * Comparar contra Python mediria também a diferença entre a `libm` e o
 * `math` do CPython — que é outra coisa, e misturaria duas perguntas.
 *
 * O `dados/gera.py` imprime uma terceira soma, em Python, de propósito: se ela
 * divergir desta por mais que a tolerância, isso é informação sobre a `libm`,
 * e não sobre o kernel.
 *
 * ## A acumulação é `double`, e o cálculo é `float`
 *
 *     float  t = sinf(x) * cosf(x) + x * x;
 *     double soma += t;
 *
 * Isto é deliberado e espelha o que o kernel de GPU faz. Um milhão de termos
 * somados em `float` perderia precisão pela ORDEM da soma, e a perda seria
 * maior que a diferença entre as implementações de `sin` — que é o que o
 * projeto quer medir.
 *
 * E o cálculo de cada termo é em `float` porque é o que uma GPU faz: precisão
 * dupla em GPU é opcional, lenta, e em muitas não existe.
 *
 * ## `sinf` e não `sin`
 *
 * `sinf` é a versão de precisão simples. Usar `sin` (double) e truncar depois
 * daria um resultado MAIS preciso que qualquer GPU, e a comparação acusaria
 * divergência onde o kernel está correto para o contrato dele.
 *
 * O OpenCL garante ≤ 4 ulp para `sin` em `float`. A referência tem de estar na
 * mesma classe de precisão, senão a tolerância teria de absorver a diferença
 * entre `float` e `double` — que é mil vezes maior.
 */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

/* O termo, isolado numa função para que as três implementações (esta, o
 * OpenCL e os shaders) tenham a MESMA ordem de operações escrita.
 *
 * `sinf(x) * cosf(x) + x * x` e não `x * x + sinf(x) * cosf(x)`: a soma de
 * ponto flutuante não é comutativa em presença de arredondamento, e fixar a
 * ordem aqui é parte do contrato do KERNEL.md. */
static float termo(float x)
{
    return sinf(x) * cosf(x) + x * x;
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "uso: referencia <x.bin>\n");
        return 64;
    }

    FILE *fh = fopen(argv[1], "rb");
    if (!fh) {
        fprintf(stderr, "erro: nao consegui abrir %s\n", argv[1]);
        return 66;
    }

    /* O tamanho vem do arquivo, e não de uma constante.
     *
     * Uma constante `N` aqui e outra no gerador seriam duas fontes para o
     * mesmo número, e este portfólio já pagou por isso: o `saldo_inicial` do
     * p10 foi acrescentado ao esquema e esquecido no CSV, e três
     * implementações rodaram com um domínio diferente das outras sem que nada
     * acusasse. */
    if (fseek(fh, 0, SEEK_END) != 0) {
        fprintf(stderr, "erro: fseek falhou\n");
        fclose(fh);
        return 70;
    }
    long bytes = ftell(fh);
    rewind(fh);

    if (bytes <= 0 || bytes % 4 != 0) {
        fprintf(stderr, "erro: %ld bytes nao e multiplo de 4 (float32)\n",
                bytes);
        fclose(fh);
        return 65;
    }
    size_t n = (size_t)bytes / 4;

    float *x = malloc(n * sizeof(float));
    if (!x) {
        fprintf(stderr, "erro: malloc de %zu floats falhou\n", n);
        fclose(fh);
        return 71;
    }

    size_t lidos = fread(x, sizeof(float), n, fh);
    fclose(fh);
    if (lidos != n) {
        fprintf(stderr, "erro: li %zu de %zu floats\n", lidos, n);
        free(x);
        return 65;
    }

    /* A soma, em `double`. Ver o cabeçalho. */
    double soma = 0.0;
    for (size_t i = 0; i < n; i++)
        soma += (double)termo(x[i]);

    /* `%.17g` é o que garante ida-e-volta exata de um `double` em decimal.
     *
     * Com menos dígitos, a comparação entre as implementações mediria a
     * FORMATAÇÃO em vez da aritmética — e este portfólio já corrigiu
     * exatamente esse erro em dois projetos. */
    printf("n=%zu\n", n);
    printf("soma=%.17g\n", soma);
    free(x);
    return 0;
}
