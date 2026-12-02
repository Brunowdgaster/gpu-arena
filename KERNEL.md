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

O OpenCL especifica ≤ 4 ulp para `sin` em precisão simples. GLSL/SPIR-V não
especifica nada para `sin` — a implementação é livre. CUDA documenta 2 ulp para
`sinf`. **São três contratos diferentes para a mesma função**, e isso é o
conteúdo do projeto, não um detalhe.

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

### Compilado: GLSL e HLSL para o mesmo SPIR-V

O `glslangValidator` aceita **as duas** linguagens como entrada e emite SPIR-V.
Isso permite uma comparação que não precisa de GPU nenhuma:

> O mesmo kernel, escrito em GLSL e em HLSL, compilado para SPIR-V — e o
> SPIR-V **comparado instrução a instrução**.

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
