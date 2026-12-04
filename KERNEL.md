# O kernel que todas as APIs têm de calcular

Um único cálculo, escrito em quantas linguagens de GPU esta máquina permitir
verificar — e **verificar** aqui tem dois significados diferentes, que este
arquivo separa antes de qualquer número.

## O cálculo

Redução com acumulação em precisão dupla sobre um vetor de `float`:

```
para cada i:   t[i] = sin(x[i]) * cos(x[i]) + x[i] * x[i]
resultado  =   soma de t[i], em double
```

### Por que `sin`/`cos` e não só uma soma

Porque uma soma de `float` mediria só a ordem das operações, e **toda** API daria
um resultado diferente por isso — o que não distingue nada. As funções
transcendentais acrescentam a pergunta que importa num projeto de GPU:

> `sin` em GPU **não é** `sin` em CPU. Cada plataforma tem uma precisão
> garantida diferente, e nenhuma delas é "correta a 0,5 ulp".

**São quatro contratos diferentes para a mesma função**, e isso é o conteúdo
do projeto, não um detalhe:

| API | contrato para `sin` em f32 | espécie |
|---|---|---|
| **OpenCL** | ≤ 4 ulp | relativo, sem limite de intervalo |
| **CUDA** | 2 ulp (`sinf`) | relativo, sem limite de intervalo |
| **GLSL / HLSL** | **nenhum** — a especificação diz só "o seno de x" | — |
| **WGSL** | erro **absoluto** ≤ 2⁻¹¹, **e só em [−π, π]** | absoluto, com intervalo |

A linha do WGSL foi lida na especificação, não de memória — seção 15.7.4.1,
*Accuracy of Concrete Floating Point Expressions*, que diz ao pé da letra:

> `sin(x)` — "Absolute error at most 2⁻¹¹ when `x` is in the interval [−π, π]"

E ela é de uma **espécie diferente** das outras duas que existem, por dois
motivos que mudam o que a garantia vale:

1. **É absoluto, não relativo.** ULP é proporcional à magnitude do resultado;
   2⁻¹¹ não é. Perto de `sin(x) ≈ 0`, 4 ulp valem algo como 1e-45 e 2⁻¹¹ vale
   **0,000488** — a garantia do WGSL ali é ordens de grandeza mais frouxa.

2. **Tem intervalo, e fora dele não é "pior": é indefinida.** A mesma seção:
   *"When the accuracy for an operation is specified over an input range, the
   accuracy is undefined for input values outside that range."*

O segundo ponto é verificável contra os dados **deste** projeto, e foi
medido: o `dados/gera.py` gera com `rng.uniform(-math.pi, math.pi)`, e uma
varredura de `dados/x.bin` deu **0 de 1.000.000** fora de [−π, π]. O bound do
WGSL cobre 100% das entradas aqui.

Isso é **coincidência**, e dizer o contrário seria fraude: os dados foram
escolhidos antes de o WGSL entrar no projeto. Com uma faixa mais larga a
conclusão se inverteria — a garantia do OpenCL continuaria valendo em todo
lugar, e a do WGSL deixaria de existir para a maior parte das entradas.

> E há um bônus que vale registrar porque contraria a expectativa: o WGSL é o
> **único dos quatro** que especifica as operações básicas. `x + y` e `x * y`
> são *"Correctly rounded"*. (`x / y` não é: *"2.5 ULP"*.) Este kernel usa só
> `*` e `+` fora das transcendentais, então em WGSL o resto da conta tem
> garantia exata de arredondamento — que GLSL e HLSL não dão.

### E por que a soma é em `double`

Porque somar um milhão de `float` em `float` perde precisão pela ordem, e a
perda é maior que a diferença entre as implementações de `sin`. Acumular em
`double` isola o que se quer medir: a **diferença entre os `sin`**, não a
diferença entre as somas.

## As duas formas de verificação, e por que elas não se misturam

Esta máquina é um **i5-8250U sem GPU dedicada**. Isso não impede o projeto; o
que ele faz é separar o que pode ser **executado** do que pode ser
**compilado**, e nunca apresentar um como o outro.

| nível | o que é verificado | APIs |
|---|---|---|
| **executado** | o resultado numérico, contra a referência em C | OpenCL (via POCL, em CPU) |
| **compilado** | o código intermediário, comparado entre as linguagens | GLSL, HLSL, WGSL |
| **bloqueado** | nada — exige hardware que esta máquina não tem | CUDA, Triton, Metal |

### Executado: OpenCL em CPU

`pocl` (Portable Computing Language) é uma implementação de OpenCL que roda na
CPU. O kernel é o **mesmo** que rodaria numa GPU: mesma linguagem, mesmo
`clBuildProgram`, mesmas chamadas de API.

O que ele **não** dá é desempenho. Nenhum número de tempo sai deste projeto, e
a razão está escrita no README: medir tempo de um kernel de GPU rodando em CPU
mediria o POCL.

### Compilado: GLSL, HLSL e WGSL para o mesmo SPIR-V

O `glslangValidator` aceita **GLSL e HLSL** como entrada e emite SPIR-V; o
`naga` faz o mesmo para **WGSL**. Isso permite uma comparação que não precisa
de GPU nenhuma:

> O mesmo kernel, escrito em três linguagens, compilado para SPIR-V — e o
> SPIR-V **comparado instrução a instrução**.

> **Esta linha prometia WGSL desde o primeiro commit do projeto (`d171db9`), e
> não havia arquivo nenhum.** A tabela de níveis logo acima listava
> "GLSL, HLSL, WGSL" em *compilado* enquanto o diretório `wgsl/` não existia.
>
> É o defeito que este portfólio persegue em toda parte: **um rótulo que nada
> verifica apodrece** — e aqui ele nasceu podre, porque descrevia uma intenção
> como se fosse um estado. A dívida foi quitada em 2026-12-03, e o
> `verifica.sh` agora **falha** se o `wgsl/kernel.wgsl` sumir, para que a
> promessa e o arquivo não voltem a se separar.

É a mesma ideia do `p01-metal-vm` (dez implementações, um bytecode) e do
`p02-forge-lang` (sete linguagens, uma saída byte a byte), aplicada a shaders.

E a comparação **não** é de bytes crus: SPIR-V tem IDs de resultado que o
compilador numera, e dois arquivos equivalentes podem ter numeração diferente.
A comparação é sobre o **desmontado** (`spirv-dis`), normalizado — ver
`python/compara_spirv.py`.

### Bloqueado: o que esta máquina não faz

| API | o que falta |
|---|---|
| **CUDA** | GPU NVIDIA. O `nvcc` compila sem placa, mas nada executa |
| **Triton** | GPU NVIDIA; o Triton gera PTX e precisa de uma para rodar |
| **Metal** | macOS. O compilador não existe para Linux |

Estão listadas aqui para que a ausência seja **declarada**, e não descoberta
por quem conta as pastas. Não são "a fazer": são **bloqueadas por hardware**, e
nenhuma depende de mais trabalho.

> O CUDA tem um caminho parcial: `nvcc` compila para PTX sem GPU presente, e o
> PTX pode ser inspecionado. Se isso entrar, entra com o rótulo
> *compilado-mas-não-executado* — nunca na mesma tabela de quem executou.

## O conjunto de entrada

`dados/x.bin`: um milhão de `float32`, gerado por `dados/gera.py` com semente
fixa.

Os valores vão de `-π` a `π`, e não de `0` a `1`. O motivo é específico: as
implementações de `sin` divergem mais perto dos extremos do intervalo de
redução de argumento, e um conjunto em `[0, 1]` esconderia a diferença que o
projeto quer medir.

## A tolerância, e de onde ela vem

Comparação byte a byte **não serve aqui**, pela mesma razão do
`p05-datalab`: as implementações de `sin` são livres dentro do contrato de cada
plataforma.

Então o critério é:

| comparação | critério | por quê |
|---|---|---|
| OpenCL contra a referência em C | erro relativo ≤ `1e-5` | o OpenCL garante 4 ulp para `sin` em `float`, e um milhão de termos acumula |
| GLSL contra HLSL (SPIR-V) | instruções equivalentes | não é número: é código |

O `1e-5` não é um número escolhido até o teste passar — ele vem de 4 ulp de
`float` (≈ `4 × 1,2e-7`) propagados pela soma, e está derivado no README com a
conta.
