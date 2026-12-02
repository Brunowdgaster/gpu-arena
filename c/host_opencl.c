/* host_opencl.c — o host que compila e executa `opencl/kernel.cl`.
 *
 *     gcc -O2 -o build/host_opencl c/host_opencl.c -lOpenCL -lm
 *     ./build/host_opencl dados/x.bin opencl/kernel.cl
 *
 * ## Por que o host é C, e não Python com pyopencl
 *
 * Para não acrescentar dependência. O `ocl-icd-opencl-dev` já está instalado
 * (é o que fornece `libOpenCL`), e o `pyopencl` traria mais um pacote pip
 * para fazer o que a API em C faz direto.
 *
 * E há uma razão melhor: a API em C é a API de verdade. Um host em Python
 * esconde `clGetPlatformIDs`, `clBuildProgram` e o tratamento de erro atrás de
 * objetos — e é justamente no tratamento de erro que este arquivo tem o que
 * mostrar.
 *
 * ## Todo retorno é verificado, e isso não é zelo
 *
 * O OpenCL devolve códigos de erro em TODA chamada, e ignorá-los é o modo de
 * falha clássico da API: um `clBuildProgram` que falha deixa o programa num
 * estado inválido, e o `clEnqueueNDRangeKernel` seguinte devolve
 * `CL_INVALID_PROGRAM_EXECUTABLE` — um erro que fala de executável e não
 * menciona que o kernel não compilou.
 *
 * Por isso há a macro `VERIFICA`, e por isso o log de compilação é impresso
 * **sempre que o build falha**, com `clGetProgramBuildInfo`. Sem isso, um erro
 * de sintaxe no `.cl` aparece como "falhou ao enfileirar" e a mensagem do
 * compilador fica no servidor, inacessível.
 */
#define CL_TARGET_OPENCL_VERSION 300

#include <CL/cl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* `VERIFICA` aborta com o nome da chamada e o código.
 *
 * O código numérico é impresso porque os nomes simbólicos do OpenCL não têm
 * uma função de conversão no padrão — não há `clGetErrorString`. Imprimir o
 * número permite procurá-lo no `cl.h`, que é o que se faz na prática. */
#define VERIFICA(expr)                                                        \
    do {                                                                      \
        cl_int _e = (expr);                                                   \
        if (_e != CL_SUCCESS) {                                               \
            fprintf(stderr, "erro %d em: %s\n", (int)_e, #expr);              \
            return 70;                                                        \
        }                                                                     \
    } while (0)

static char *le_tudo(const char *caminho, size_t *tam)
{
    FILE *fh = fopen(caminho, "rb");
    if (!fh)
        return NULL;
    if (fseek(fh, 0, SEEK_END) != 0) {
        fclose(fh);
        return NULL;
    }
    long n = ftell(fh);
    rewind(fh);
    if (n < 0) {
        fclose(fh);
        return NULL;
    }
    char *buf = malloc((size_t)n + 1);
    if (!buf) {
        fclose(fh);
        return NULL;
    }
    size_t lidos = fread(buf, 1, (size_t)n, fh);
    fclose(fh);
    buf[lidos] = '\0';
    if (tam)
        *tam = lidos;
    return buf;
}

int main(int argc, char **argv)
{
    if (argc != 3) {
        fprintf(stderr, "uso: host_opencl <x.bin> <kernel.cl>\n");
        return 64;
    }

    /* ---------------------------------------------------------- a entrada */
    size_t bytes = 0;
    char *bruto = le_tudo(argv[1], &bytes);
    if (!bruto) {
        fprintf(stderr, "erro: nao consegui ler %s\n", argv[1]);
        return 66;
    }
    if (bytes == 0 || bytes % 4 != 0) {
        fprintf(stderr, "erro: %zu bytes nao e multiplo de 4\n", bytes);
        free(bruto);
        return 65;
    }
    const size_t n = bytes / 4;
    const float *x = (const float *)bruto;

    /* ------------------------------------------------------- a plataforma */
    cl_uint n_plat = 0;
    VERIFICA(clGetPlatformIDs(0, NULL, &n_plat));
    if (n_plat == 0) {
        fprintf(stderr, "erro: nenhuma plataforma OpenCL\n");
        free(bruto);
        return 69;
    }
    cl_platform_id plat;
    VERIFICA(clGetPlatformIDs(1, &plat, NULL));

    char nome_plat[256] = {0};
    VERIFICA(clGetPlatformInfo(plat, CL_PLATFORM_NAME, sizeof nome_plat,
                               nome_plat, NULL));

    /* `CL_DEVICE_TYPE_ALL` e não `CL_DEVICE_TYPE_GPU`.
     *
     * Nesta máquina não há GPU com driver OpenCL, e pedir GPU daria
     * `CL_DEVICE_NOT_FOUND` — um erro que parece de configuração e é de
     * hardware. Pedir ALL faz o POCL devolver a CPU, que é o que o
     * `KERNEL.md` declara como o nível "executado". */
    cl_device_id dev;
    VERIFICA(clGetDeviceIDs(plat, CL_DEVICE_TYPE_ALL, 1, &dev, NULL));

    char nome_dev[256] = {0};
    VERIFICA(clGetDeviceInfo(dev, CL_DEVICE_NAME, sizeof nome_dev, nome_dev,
                             NULL));
    printf("plataforma=%s\n", nome_plat);
    printf("dispositivo=%s\n", nome_dev);

    cl_int err = CL_SUCCESS;
    cl_context ctx = clCreateContext(NULL, 1, &dev, NULL, NULL, &err);
    VERIFICA(err);
    cl_command_queue fila = clCreateCommandQueueWithProperties(ctx, dev, NULL,
                                                               &err);
    VERIFICA(err);

    /* ---------------------------------------------------------- o programa */
    size_t tam_fonte = 0;
    char *fonte = le_tudo(argv[2], &tam_fonte);
    if (!fonte) {
        fprintf(stderr, "erro: nao consegui ler %s\n", argv[2]);
        free(bruto);
        return 66;
    }
    const char *fontes[1] = {fonte};
    cl_program prog = clCreateProgramWithSource(ctx, 1, fontes, &tam_fonte,
                                                &err);
    VERIFICA(err);

    /* AS FLAGS DE COMPILAÇÃO, e o que está AUSENTE delas.
     *
     * `-cl-std=CL1.2` fixa a versão da linguagem: sem isso, o POCL escolhe a
     * mais nova que suporta, e uma atualização dele mudaria a semântica sem
     * avisar.
     *
     * O que NÃO está aqui, de propósito:
     *
     *   -cl-fast-relaxed-math   autoriza reassociar e trocar funções por
     *                           aproximações. É o `-ffast-math` do OpenCL, e
     *                           ligá-lo transformaria este kernel numa
     *                           medição do otimizador.
     *   -cl-unsafe-math-optimizations   idem, pior.
     *   -cl-mad-enable          permite fundir multiplicação e adição numa
     *                           instrução `mad`, que arredonda UMA vez em vez
     *                           de duas. Mudaria o resultado no último bit e
     *                           a comparação acusaria divergência onde o
     *                           kernel está correto.
     *
     * A tolerância de 1e-5 do projeto é derivada dos 4 ulp que o OpenCL
     * garante para `sin`. Qualquer uma dessas flags invalida essa derivação. */
    const char *flags = "-cl-std=CL1.2";
    err = clBuildProgram(prog, 1, &dev, flags, NULL, NULL);
    if (err != CL_SUCCESS) {
        /* O log de compilação, SEMPRE que o build falha.
         *
         * Sem isto, um erro de sintaxe no `.cl` apareceria como
         * `CL_BUILD_PROGRAM_FAILURE` (-11) e a mensagem do compilador ficaria
         * inacessível — o sintoma mais frustrante de quem começa em OpenCL. */
        size_t tam_log = 0;
        clGetProgramBuildInfo(prog, dev, CL_PROGRAM_BUILD_LOG, 0, NULL,
                              &tam_log);
        char *log = malloc(tam_log + 1);
        if (log) {
            clGetProgramBuildInfo(prog, dev, CL_PROGRAM_BUILD_LOG, tam_log,
                                  log, NULL);
            log[tam_log] = '\0';
            fprintf(stderr, "o kernel NAO compilou (erro %d):\n%s\n",
                    (int)err, log);
            free(log);
        } else {
            fprintf(stderr, "o kernel NAO compilou (erro %d), e nao consegui "
                            "alocar para o log\n", (int)err);
        }
        free(bruto);
        free(fonte);
        return 65;
    }

    cl_kernel kern = clCreateKernel(prog, "kernel_termos", &err);
    VERIFICA(err);

    /* ---------------------------------------------------------- os buffers */
    cl_mem buf_x = clCreateBuffer(ctx, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR,
                                  n * sizeof(float), (void *)x, &err);
    VERIFICA(err);
    cl_mem buf_t = clCreateBuffer(ctx, CL_MEM_WRITE_ONLY, n * sizeof(float),
                                  NULL, &err);
    VERIFICA(err);

    cl_uint n_arg = (cl_uint)n;
    VERIFICA(clSetKernelArg(kern, 0, sizeof(cl_mem), &buf_x));
    VERIFICA(clSetKernelArg(kern, 1, sizeof(cl_mem), &buf_t));
    VERIFICA(clSetKernelArg(kern, 2, sizeof(cl_uint), &n_arg));

    /* O global size arredondado para cima, múltiplo do local.
     *
     * É por isso que o kernel tem o guarda `if (i >= n) return`: com n = 10000
     * e local = 64, o global vira 10048, e 48 work-items leriam fora do
     * buffer. Sem o guarda isso é leitura de memória não inicializada — o
     * resultado muda a cada execução, e o sintoma parece
     * não-determinismo em vez de falta de limite. */
    const size_t local = 64;
    const size_t global = ((n + local - 1) / local) * local;

    VERIFICA(clEnqueueNDRangeKernel(fila, kern, 1, NULL, &global, &local, 0,
                                    NULL, NULL));
    VERIFICA(clFinish(fila));

    float *t = malloc(n * sizeof(float));
    if (!t) {
        fprintf(stderr, "erro: malloc de %zu floats falhou\n", n);
        free(bruto);
        free(fonte);
        return 71;
    }
    VERIFICA(clEnqueueReadBuffer(fila, buf_t, CL_TRUE, 0, n * sizeof(float), t,
                                 0, NULL, NULL));

    /* A soma no HOST, em `double`, na ordem dos índices.
     *
     * Ver o cabeçalho de `opencl/kernel.cl`: uma redução em árvore na GPU daria
     * uma ORDEM de soma diferente da referência em C, e divergiria por um
     * motivo que não é o `sin`. */
    double soma = 0.0;
    for (size_t i = 0; i < n; i++)
        soma += (double)t[i];

    printf("n=%zu\n", n);
    printf("soma=%.17g\n", soma);

    free(t);
    clReleaseMemObject(buf_x);
    clReleaseMemObject(buf_t);
    clReleaseKernel(kern);
    clReleaseProgram(prog);
    clReleaseCommandQueue(fila);
    clReleaseContext(ctx);
    free(bruto);
    free(fonte);
    return 0;
}
