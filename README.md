# gpu-arena — o mesmo kernel, executado onde dá e compilado onde não dá

<!-- APRESENTACAO: gerado por p12-toolbelt/lua/apresenta.lua -->

## Sobre este repositório — **P06 de 14**

### O que este projeto faz

**A mesma conta, feita por uma placa de vídeo.**

Uma placa de vídeo não é mais rápida que o processador por ser "melhor": ela é
diferente. Em vez de fazer uma conta muito rápido, ela faz **milhares de contas
iguais ao mesmo tempo**. O programinha que roda nela se chama *kernel* — nada a
ver com o kernel do Linux.

Escrever esse programinha exige uma linguagem própria, e existem várias,
incompatíveis entre si. Aqui o mesmo cálculo foi escrito em várias delas.

**Esta máquina não tem placa NVIDIA nem é um Mac**, e esse é o ponto deste
repositório: ele separa o que **executou de verdade**, o que apenas **compilou
e foi validado**, e o que **não roda aqui** — e nunca apresenta o terceiro como
se fosse o primeiro.

### Por que ele existe

Este é o **projeto P06 — `gpu-arena`**, o sexto de **catorze projetos** de um portfólio
cuja finalidade é demonstrar domínio do **maior número possível de
linguagens de programação** — hoje **102 linguagens distintas**, e cada
uma **verificada por execução**, não por aparecer numa lista.

São catorze projetos em **quinze repositórios**: o décimo quinto é o **índice**, que guarda o
plano, o ambiente e a contagem do conjunto — e não é um projeto.

O que isso quer dizer, concretamente: nenhuma linguagem entra na contagem
por ter um arquivo no repositório. Ela entra quando existe uma suíte que a
**roda** e compara o resultado com uma referência independente — e quando
essa suíte passa na integração contínua, numa máquina limpa. São
**121 de 132** itens feitos no conjunto.

O índice — o plano dos catorze projetos, o ambiente completo e a contagem
auditável — está em
**[poliglota](https://github.com/Brunowdgaster/poliglota)**, onde este repositório
aparece como **P06**.

### As cinco linguagens deste projeto

- **C**
- **GLSL**
- **HLSL**
- **OpenCL**
- **WGSL**

O plano deste projeto previa **oito**, e **cinco** estão feitas. O que falta
está nomeado no `ROADMAP.md` do índice, com o motivo — e o motivo nunca
é *"depois eu vejo"*: é hardware que não existe aqui, conta paga, ou
permissão que o ambiente nega.

### As ferramentas usadas, e por quê

O mesmo *kernel* de computação, executado onde dá — e este é o repositório
que mais **declara o que não roda**. Sem GPU NVIDIA e sem máquina Apple,
CUDA, Triton e Metal não executam, e isso está escrito, não escondido — e desde 2026-12-06 com o motivo **certo** de cada um: dois são hardware, e o CUDA é uma instalação que falta.

O que roda, roda de verdade: `glslangValidator` e `spirv-tools` compilam e
**validam** GLSL e HLSL para SPIR-V **sem placa de vídeo**, e `spirv-dis`
desmonta o módulo para que afirmações sobre ele sejam `grep -c` em vez de
promessa. OpenMP e C puro dão a base de comparação na CPU.

Toda ferramenta instalada para este portfólio está registrada no
**[AMBIENTE.md](https://github.com/Brunowdgaster/poliglota/blob/main/AMBIENTE.md)**
do índice — com versão, tamanho em disco, **o comando que a desinstala**
e o motivo de ela existir. **Nada foi pago**: a regra declarada do
portfólio é usar apenas o que é gratuito e sem cadastro.

### Como foi desenvolvido

A honestidade aqui é o produto. Cada item traz um **nível declarado**:
*executado*, *compilado e validado*, ou *não executável nesta máquina* — e o
terceiro nunca é apresentado como os outros dois.

Compilar sem executar parece pouco, mas não é vazio: um módulo SPIR-V
validado prova que o código é *bem-formado* para a GPU, e a contagem de
instruções de ponto flutuante no desmontado prova propriedades do kernel que
nem a execução mostraria tão claramente.

O método é o mesmo nos catorze repositórios: **a afirmação
vem sempre com o comando que a verifica**. Quando uma ferramenta falta, a
suíte diz `pulado` em vez de passar em silêncio — e a variável de
ambiente **`P06_EXIGE=1`** transforma pulo em falha, que é o modo que a
integração contínua usa. *Verde porque a ferramenta faltou* não é verde.

<!-- FIM APRESENTACAO -->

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
| OpenCL | **≤ 4 ulp**, especificado — relativo, sem limite de intervalo |
| CUDA | 2 ulp, documentado — relativo, sem limite de intervalo |
| GLSL / SPIR-V | **nenhuma** — a implementação é livre |
| HLSL | **nenhuma** |
| **WGSL** | erro **absoluto** ≤ 2⁻¹¹, **e só em [−π, π]** |

São contratos diferentes para a mesma função, e isso decide o desenho do
projeto: onde há garantia, compara-se **número**; onde não há, compara-se
**código**.

A linha do WGSL foi lida na especificação (seção 15.7.4.1, *Accuracy of
Concrete Floating Point Expressions*) e não de memória, e ela é de uma
**espécie diferente** das outras duas que existem:

- **absoluta, não relativa.** ULP acompanha a magnitude do resultado; 2⁻¹¹
  não. Perto de `sin(x) ≈ 0`, 4 ulp valem algo como 1e-45 e 2⁻¹¹ vale
  **0,000488** — ali a garantia do WGSL é ordens de grandeza mais frouxa;
- **com intervalo, e fora dele não é "pior": é indefinida.** A especificação:
  *"the accuracy is undefined for input values outside that range"*.

O segundo ponto é verificável contra os dados deste projeto, e foi medido: o
`dados/gera.py` gera com `rng.uniform(-math.pi, math.pi)`, e uma varredura de
`dados/x.bin` deu **0 de 1.000.000** fora de [−π, π]. O bound do WGSL cobre
100% das entradas aqui — **por coincidência**, porque os dados foram
escolhidos antes de o WGSL entrar. Com uma faixa mais larga a conclusão se
inverteria.

> E um detalhe que contraria a expectativa: o WGSL é o **único dos cinco** que
> especifica as operações básicas. `x + y` e `x * y` são *"Correctly
> rounded"*; `x / y` não é (*"2.5 ULP"*). Este kernel só usa `*` e `+` fora
> das transcendentais.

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

## Nível COMPILADO: GLSL, HLSL e WGSL para o mesmo SPIR-V

Rodar um compute shader exige driver Vulkan com dispositivo, que esta máquina
não tem. Mas o `glslangValidator` aceita **as duas** linguagens como entrada e
emite SPIR-V — o que permite uma verificação que não precisa de GPU:

> O mesmo kernel, em GLSL, HLSL e WGSL, compilado para SPIR-V — e o SPIR-V
> comparado.

As duas primeiras vão pelo `glslangValidator`; a terceira vai pelo **`naga`**,
o compilador de referência do WebGPU (o mesmo que o Firefox e o `wgpu` usam),
porque o `glslangValidator` não aceita WGSL.

É a ideia do [`p01-metal-vm`](https://github.com/Brunowdgaster/metal-vm) (dez
implementações, um bytecode) aplicada a shaders.

### A comparação é em três níveis, com critérios diferentes

Comparar os **bytes** não serviria: SPIR-V numera resultados com IDs que o
compilador escolhe. Medido: o GLSL terminou com `Bound: 59` e o HLSL com
`Bound: 99` para o mesmo kernel.

| nível | critério | resultado |
|---|---|---|
| conjunto de instruções estendidas | tem de ser o mesmo | ✅ os **três** importam `GLSL.std.450` |
| **sequência aritmética** | tem de ser **idêntica** | ✅ `Sin → Cos → FMul → FMul → FAdd` |
| movimento de dados | **medido, não exigido** | ⚠️ difere |

O primeiro nível importa porque, se um usasse `GLSL.std.450 Sin` e o outro uma
aproximação própria, o cálculo seria outro — e a sequência poderia coincidir.

Essa era a dúvida real ao trazer o WGSL: o `naga` é um compilador
independente, de outro projeto, e nada o obrigava a usar o mesmo conjunto
estendido. Uma sonda foi feita antes de escrever a comparação, e ele usa:
`%41 = OpExtInst %float %1 Sin %40`, com `%1 = OpExtInstImport "GLSL.std.450"`.

### O movimento de dados difere, e isso não é defeito

```
                  Load  Store  AccessChain    bytes
   glsl             10      3            4     1584
   hlsl              3      1            3     1304
   wgsl              3      1            6     1180
```

O GLSL recarrega `xi` a cada uso; o HLSL propaga o valor. **Os três front-ends
emitem o mesmo cálculo com quantidades diferentes de carregamento**, e exigir
igualdade aqui reprovaria três módulos corretos.

#### A previsão sobre o WGSL, e a metade dela que errou

O comentário em `wgsl/kernel.wgsl` previu, **antes da medição**, que o WGSL se
pareceria com o HLSL — porque os dois passam o `n` por uniform buffer, e só o
GLSL usa `push_constant`.

**Acertou em Load e Store:** 3 e 1, idênticos ao HLSL, contra 10 e 3 do GLSL.

**Errou em AccessChain:** o WGSL emite **6**, o dobro do HLSL e mais que o
GLSL — e ainda assim produz o **menor módulo dos três**, 1180 bytes.

Mais instruções de endereçamento com menos bytes no total não é contradição:
`OpAccessChain` é barato, e o que o `naga` economiza está em decoração, tipos
intermediários e nomes de depuração que ele não emite. Mas a previsão não
cobria isso, e está registrada no arquivo como previsão parcialmente errada —
porque **uma previsão que só se escreve depois de medir não é previsão**.

Por isso esse nível é medido e não verificado — e por isso nenhum dos dois é
compilado com `-O`: o otimizador normalizaria justamente essa diferença, e a
comparação diria que são iguais escondendo que os front-ends decidem diferente.

> Comparar o código **não otimizado** mostra o que cada compilador *gera*.
> Comparar o otimizado mostraria o que o otimizador *converge*. As duas
> perguntas são válidas, e esta é a primeira.

## Nível BLOQUEADO: o que esta máquina não faz

| API | o que falta | é hardware? |
|---|---|---|
| **CUDA** | o `nvcc`, que **não está instalado** — a GPU existe e o WSL2 a enxerga | **não** |
| **Triton** | exige *compute capability* **sm_70**; esta GPU é **sm_61** | **sim** |
| **Metal** | macOS; o compilador não existe para Linux | **sim** |

> ## Correção (2026-12-06): o CUDA não é bloqueio de hardware
>
> Esta tabela dizia *"**CUDA** — GPU NVIDIA. O `nvcc` compila sem placa, mas
> nada executa"*, e a linha seguinte dizia que as três eram **bloqueadas por
> hardware**, nenhuma dependendo de mais trabalho. Isso era **falso para o
> CUDA**, e a medição é trivial:
>
> ```
> $ nvidia-smi --query-gpu=name,compute_cap,memory.total --format=csv
> NVIDIA GeForce MX150, 6.1, 2048 MiB      # dentro do WSL2
> $ ls /dev/dxg
> /dev/dxg                                  # a passagem de GPU está ativa
> $ command -v nvcc
>                                           # vazio: só isto falta
> ```
>
> Esta máquina **tem** GPU NVIDIA — uma MX150 de 2 GB, *compute capability*
> 6.1 — e o WSL2 a expõe. O que falta para o CUDA executar é o
> `nvidia-cuda-toolkit`, que está no apt, é gratuito, e nunca foi instalado.
>
> O `sm_61` **é** bloqueio real para o **Triton**, que exige `sm_70`, e o
> Metal **é** bloqueio real por exigir macOS. O erro foi **generalizar de dois
> para três**: "nenhuma depende de mais trabalho" ficou verdadeiro para duas e
> falso para a terceira, e a frase cobriu as três.
>
> É a **quarta vez** que este portfólio escreve *"bloqueado"* sem sondar — a
> anterior foi o Swift, declarado sem *toolchain* gratuito em três lugares
> quando ele estava no apt do Ubuntu. A regra que ficou escrita nos repos era
> exatamente **sondar antes de escrever "bloqueado"**, e ela foi violada no
> mesmo arquivo que a enuncia.

As duas que **são** bloqueio de hardware estão aqui para que a ausência seja
**declarada**, e não descoberta por quem conta as pastas.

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
| **WGSL** | compilado (SPIR-V), via `naga` | ✅ feito |
| **CUDA** | nenhum: o `nvcc` não está instalado | **não é hardware** — ver a correção acima |
| **Triton** | nenhum: exige `sm_70`, esta GPU é `sm_61` | bloqueado por hardware |
| **Metal** | nenhum sem macOS | bloqueado por hardware |

**Duas** das três dependem de hardware — Triton exige `sm_70` e esta GPU é
`sm_61`; Metal exige macOS. A terceira, **CUDA, depende de uma instalação**
que nunca foi feita: a GPU está aqui e o WSL2 a enxerga. Ela está listada como
*compilado-não-executado* porque é o que ela é hoje, não porque seja
impossível.

### A dívida que o WGSL quitou

Esta linha dizia **"a fazer"**, e era a parte honesta. A desonesta estava no
`KERNEL.md`, que desde o **primeiro commit do projeto** (`d171db9`) listava
"GLSL, HLSL, WGSL" no nível *compilado* — enquanto o diretório `wgsl/` não
existia.

Dois documentos do mesmo repositório, um dizendo *a fazer* e o outro dizendo
*feito*, por meses. É o defeito que este portfólio persegue em toda parte: um
rótulo que nada verifica apodrece — e este nasceu podre, porque descrevia uma
intenção como se fosse um estado.

A suíte agora **falha** se qualquer um dos três kernels sumir, com o nome do
arquivo que falta. Verificado por mutação: removendo `wgsl/kernel.wgsl`, ela
sai com `4 passaram, 2 falharam`.

## Licença

MIT — ver [LICENSE](LICENSE).
