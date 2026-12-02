# gpu-arena — o mesmo kernel, executado onde dá e compilado onde não dá

Um único cálculo, escrito em APIs de GPU diferentes, com **três níveis de
verificação que não se misturam**: o que executa, o que compila, e o que esta
máquina não faz.

> **Status:** 3 das 7 APIs verificadas. **OpenCL executa** (via POCL, na CPU) e
> bate com a referência em C a **2,5e-12**; **GLSL e HLSL compilam** para
> SPIR-V e a sequência aritmética dos dois é **idêntica**. CUDA, Triton e Metal
> estão **bloqueadas por hardware** — ver [o que esta máquina não
> faz](#nível-bloqueado-o-que-esta-máquina-não-faz).

Projeto 06 de 14 de um portfólio poliglota — índice em
[Brunowdgaster/poliglota](https://github.com/Brunowdgaster/poliglota).

```
./verifica.sh             # tudo, com 1 milhão de valores
./verifica.sh --pequeno   # com 10 mil, para iterar
```

O kernel e o critério estão em **[KERNEL.md](KERNEL.md)**.

## O cálculo

```
para cada i:   t[i] = sin(x[i]) * cos(x[i]) + x[i] * x[i]
resultado  =   soma de t[i], em double
```

`sin` e `cos` não são decoração. **`sin` em GPU não é `sin` em CPU**, e cada
plataforma garante uma precisão diferente:

| plataforma | garantia para `sin` em `float` |
|---|---|
| OpenCL | **≤ 4 ulp**, especificado |
| CUDA | 2 ulp, documentado |
| GLSL / SPIR-V | **nenhuma** — a implementação é livre |
| HLSL | **nenhuma** |

São contratos diferentes para a mesma função, e isso decide o desenho do
projeto: onde há garantia, compara-se **número**; onde não há, compara-se
**código**.

## Nível EXECUTADO: OpenCL na CPU

`pocl` (Portable Computing Language) implementa OpenCL sobre a CPU. O kernel é
o mesmo que rodaria numa GPU — mesma linguagem, mesmo `clBuildProgram`, mesmas
chamadas de API.

```
plataforma=Portable Computing Language
dispositivo=cpu-haswell-Intel(R) Core(TM) i5-8250U CPU @ 1.60GHz
```

E as três medições do mesmo cálculo, com **1 milhão** de valores:

| | soma | erro relativo contra o C |
|---|---|---|
| Python (`math.sin`, **double**) | `3288351.6525258231` | 4,53e-11 |
| **C (`sinf`, float)** — a referência | `3288351.6526748142` | — |
| **OpenCL (POCL)** | `3288351.6526664859` | **2,53e-12** |

O OpenCL fica **mais perto do C que o Python**, e isso é coerente: os dois
trabalham em precisão simples, enquanto o Python calcula `sin` em double.

E o erro **diminui** com mais termos — com 10 mil valores ele é 1,91e-10,
contra 2,53e-12 com um milhão. Não é sorte: os erros individuais de `sin` têm
sinais variados, e somá-los em `double` faz parte deles se cancelar. Um erro
que crescesse com o número de termos indicaria viés sistemático numa das
implementações, e seria um achado — este não cresce.

> É por isso que a referência usa `sinf` e não `sin`. Usar `sin` daria um
> resultado **mais preciso que qualquer GPU**, e a comparação acusaria
> divergência onde o kernel está correto para o contrato dele.

### A tolerância, derivada e não escolhida

`1e-5`. A derivação: o OpenCL garante ≤ 4 ulp para `sin` em `float`, e 4 ulp de
`float` são ≈ 4,8e-7 relativo. A soma acumula em `double`, o que mantém o erro
da soma abaixo do erro dos termos — então `1e-5` tem mais de uma ordem de folga
sobre o limite do contrato.

O medido é **2,53e-12** com um milhão de valores — **sete ordens** abaixo da
tolerância. Se um dia chegar perto de `1e-5`, o kernel ou o POCL mudaram.

### E o número muda com o processador, o que valida a tolerância

O CI roda no runner do GitHub, que tem outra CPU:

| CPU | o que o POCL escolhe | erro relativo |
|---|---|---|
| Intel i5-8250U (esta máquina) | `cpu-haswell` | **2,53e-12** |
| AMD EPYC 9V74 (runner) | `cpu-skylake-avx512` | **3,04e-11** |

**Doze vezes de diferença** — e as duas seis ordens abaixo da tolerância.

O POCL compila o kernel para o conjunto de instruções do processador que
encontra, e `sin` arredonda diferente em caminhos vetorizados diferentes. Isso
é exatamente o que a tolerância existe para absorver, e é por isso que ela é
**derivada do contrato** (4 ulp) e não ajustada ao que esta máquina produz.

> Uma comparação byte a byte aqui falharia no primeiro CI — e falharia por um
> motivo correto, que pareceria um defeito.

### E nenhum número de tempo sai deste projeto

Medir desempenho de um kernel de GPU rodando em CPU mediria o POCL. A tabela de
tempo não existe, e não existe por decisão — a mesma que o
[`p04-webstack`](https://github.com/Brunowdgaster/webstack) tomou sobre tamanho
de bundle e o [`p11-chain`](https://github.com/Brunowdgaster/chain) sobre gás.

## Nível COMPILADO: GLSL e HLSL para o mesmo SPIR-V

Rodar um compute shader exige driver Vulkan com dispositivo, que esta máquina
não tem. Mas o `glslangValidator` aceita **as duas** linguagens como entrada e
emite SPIR-V — o que permite uma verificação que não precisa de GPU:

> O mesmo kernel, em GLSL e em HLSL, compilado para SPIR-V — e o SPIR-V
> comparado.

É a ideia do [`p01-metal-vm`](https://github.com/Brunowdgaster/metal-vm) (dez
implementações, um bytecode) aplicada a shaders.

### A comparação é em três níveis, com critérios diferentes

Comparar os **bytes** não serviria: SPIR-V numera resultados com IDs que o
compilador escolhe. Medido: o GLSL terminou com `Bound: 59` e o HLSL com
`Bound: 99` para o mesmo kernel.

| nível | critério | resultado |
|---|---|---|
| conjunto de instruções estendidas | tem de ser o mesmo | ✅ os dois importam `GLSL.std.450` |
| **sequência aritmética** | tem de ser **idêntica** | ✅ `Sin → Cos → FMul → FMul → FAdd` |
| movimento de dados | **medido, não exigido** | ⚠️ difere |

O primeiro nível importa porque, se um usasse `GLSL.std.450 Sin` e o outro uma
aproximação própria, o cálculo seria outro — e a sequência poderia coincidir.

### O movimento de dados difere, e isso não é defeito

```
                  Load  Store  AccessChain
   glsl             10      3            4
   hlsl              3      1            3
```

O GLSL recarrega `xi` a cada uso; o HLSL propaga o valor. **Os dois front-ends
emitem o mesmo cálculo com quantidades diferentes de carregamento**, e exigir
igualdade aqui reprovaria dois módulos corretos.

Por isso esse nível é medido e não verificado — e por isso nenhum dos dois é
compilado com `-O`: o otimizador normalizaria justamente essa diferença, e a
comparação diria que são iguais escondendo que os front-ends decidem diferente.

> Comparar o código **não otimizado** mostra o que cada compilador *gera*.
> Comparar o otimizado mostraria o que o otimizador *converge*. As duas
> perguntas são válidas, e esta é a primeira.

## Nível BLOQUEADO: o que esta máquina não faz

| API | o que falta |
|---|---|
| **CUDA** | GPU NVIDIA. O `nvcc` compila sem placa, mas nada executa |
| **Triton** | GPU NVIDIA; ele gera PTX e precisa de uma para rodar |
| **Metal** | macOS. O compilador não existe para Linux |

Estão aqui para que a ausência seja **declarada**, e não descoberta por quem
conta as pastas. **Não são "a fazer": são bloqueadas por hardware**, e nenhuma
depende de mais trabalho.

A suíte imprime isso em toda execução, e verifica se `nvcc` apareceu — se um
dia aparecer, o CUDA entra com o rótulo *compilado-mas-não-executado*, **nunca**
na mesma tabela de quem executou.

## Decisões que mudariam a medição se fossem outras

| decisão | por quê |
|---|---|
| `sin` e não `native_sin` no OpenCL | `native_sin` não tem garantia nenhuma e mapeia para a instrução de hardware — a divergência mediria a plataforma, não a função. A tolerância de 1e-5 vem dos 4 ulp de `sin`, e `native_sin` a estouraria por três ordens |
| **sem** `-cl-fast-relaxed-math` | é o `-ffast-math` do OpenCL: autoriza reassociar e trocar funções por aproximações. Ligá-lo transformaria o kernel numa medição do otimizador |
| **sem** `-cl-mad-enable` | funde multiplicação e adição numa instrução que arredonda **uma** vez em vez de duas. Mudaria o último bit, e a comparação acusaria divergência onde o kernel está correto |
| a soma é no host, em `double` | uma redução em árvore na GPU daria uma **ordem** de soma diferente da referência, divergindo por um motivo que não é o `sin` |
| a ordem é `sin*cos + x*x` | ponto flutuante não é comutativo com arredondamento. A ordem é parte do contrato do `KERNEL.md`, e as três implementações a escrevem igual |
| o intervalo é `[-π, π]` | as implementações de `sin` divergem mais onde a **redução de argumento** trabalha mais. Um conjunto em `[0, 1]` esconderia a diferença que o projeto mede |
| o `.bin` é committado | 4 MB em troca de reprodutibilidade: um gerador por linguagem introduziria a diferença entre os geradores pseudoaleatórios |

## Dois defeitos do caminho

**`.hlsl` não diz o estágio ao compilador.** O `glslangValidator` classifica
pela **extensão** (`.comp`, `.vert`, ...), e sem `-S comp` ele imprime o texto
de uso inteiro — uma mensagem que não menciona estágio em lugar nenhum.

**E `std140` compilaria sem aviso lendo os valores errados.** O GLSL usa
`std430` para os buffers; o `std140` alinha arrays em múltiplos de 16 bytes, o
que para um array de `float` significa passo de 16 bytes em vez de 4. O shader
leria cada quarto valor, com três lixos entre eles, e não haveria erro nenhum.

## Roadmap

| API | nível possível aqui | situação |
|---|---|---|
| **OpenCL** | executado (POCL, CPU) | ✅ feito |
| **GLSL** | compilado (SPIR-V) | ✅ feito |
| **HLSL** | compilado (SPIR-V) | ✅ feito |
| **WGSL** | compilado — via `naga`, que é um crate Rust | a fazer |
| **CUDA** | compilado-não-executado, via `nvcc` | bloqueado por hardware |
| **Triton** | nenhum sem GPU | bloqueado por hardware |
| **Metal** | nenhum sem macOS | bloqueado por hardware |

O WGSL é o único que falta e **não** depende de hardware: o `naga` compila WGSL
para SPIR-V, e aí ele entra na mesma comparação de três níveis que GLSL e HLSL.

## Licença

MIT — ver [LICENSE](LICENSE).
