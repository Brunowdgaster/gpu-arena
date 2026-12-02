/* kernel.cl — o kernel do `KERNEL.md` em OpenCL C.
 *
 * Esta é a ÚNICA das sete APIs que **executa** nesta máquina, via POCL
 * (Portable Computing Language), que implementa OpenCL sobre a CPU. O kernel é
 * o mesmo que rodaria numa GPU: mesma linguagem, mesmo `clBuildProgram`,
 * mesmas chamadas de API.
 *
 * O que ele NÃO dá é desempenho. Nenhum número de tempo sai deste projeto —
 * medir tempo de um kernel de GPU rodando em CPU mediria o POCL.
 *
 * ## A redução em duas etapas, e por que não em uma
 *
 * Somar um milhão de termos num único work-item seria sequencial e perderia o
 * ponto de uma GPU. Somar com `atomic_add` em `float` daria um resultado
 * **não determinístico**, porque a ordem das adições atômicas depende do
 * escalonamento — e um resultado que muda a cada execução não pode ser
 * comparado com uma referência.
 *
 * Então são duas etapas:
 *
 *   1. `kernel_termos` calcula `t[i]` para cada `i`, em paralelo. Sem redução.
 *   2. a soma acontece no HOST, em `double`, na ordem dos índices.
 *
 * Isso é deliberadamente **menos** paralelo do que um kernel de GPU real
 * faria. A razão é o contrato: o `KERNEL.md` diz "a soma de t[i], em double", e
 * uma redução em árvore na GPU daria uma ordem de soma diferente da referência
 * em C — divergindo por um motivo que não é o `sin`.
 *
 * Uma redução em árvore de verdade está no roadmap, e quando entrar virá com a
 * tolerância recalculada: a ordem da soma passa a ser parte do que se mede.
 *
 * ## `native_sin` NÃO é usado, de propósito
 *
 * O OpenCL tem duas famílias:
 *
 *   * `sin(x)` — garante **≤ 4 ulp**;
 *   * `native_sin(x)` — sem garantia nenhuma; mapeia para a instrução de
 *     hardware, que em algumas GPUs tem 2^-11 de precisão relativa.
 *
 * Usar `native_sin` daria um kernel mais rápido e uma comparação sem sentido:
 * a divergência mediria a instrução da plataforma, não a implementação da
 * função. A tolerância de `1e-5` deste projeto é derivada dos 4 ulp de `sin`,
 * e `native_sin` a estouraria por três ordens de grandeza.
 */

/* `-cl-fp32-correctly-rounded-divide-sqrt` NÃO é passado pelo host, e
 * `-cl-fast-relaxed-math` também não.
 *
 * O segundo é o que mais importa: ele autoriza o compilador a reassociar e a
 * trocar funções por aproximações, e o resultado deixa de ter garantia de
 * precisão. É o `-ffast-math` do OpenCL, e ligá-lo transformaria este kernel
 * numa medição do otimizador.
 *
 * A lista completa de flags está em `python/roda_opencl.py`, perto da chamada
 * de `clBuildProgram`, para que ela seja auditável sem ler este arquivo. */

__kernel void kernel_termos(__global const float *x,
                            __global float *t,
                            const unsigned int n)
{
    /* `get_global_id(0)` é o índice deste work-item.
     *
     * O guarda `i < n` existe porque o host arredonda o global size para um
     * múltiplo do local size: com n = 1.000.000 e local = 64, o global vira
     * 1.000.000 (já é múltiplo), mas com n = 10.000 e local = 64 o global vira
     * 10.048 — e 48 work-items leriam fora do buffer.
     *
     * Sem o guarda, isso é leitura de memória não inicializada: o resultado
     * muda a cada execução, e o sintoma aparece como "o kernel é
     * não determinístico" em vez de "falta um limite". */
    const unsigned int i = get_global_id(0);
    if (i >= n)
        return;

    const float xi = x[i];

    /* A ORDEM é `sin*cos + x*x`, igual à referência em C e aos shaders.
     *
     * A soma de ponto flutuante não é comutativa em presença de
     * arredondamento. Escrever `xi * xi + sin(xi) * cos(xi)` daria um
     * resultado diferente no último bit, e a comparação acusaria divergência
     * onde o kernel está correto. */
    t[i] = sin(xi) * cos(xi) + xi * xi;
}
