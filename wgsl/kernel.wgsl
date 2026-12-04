// kernel.wgsl — o kernel do `KERNEL.md` em WGSL, a linguagem do WebGPU.
//
//     naga wgsl/kernel.wgsl build/wgsl.spv
//     spirv-val build/wgsl.spv
//     python3 python/compara_spirv.py build/glsl.spv build/hlsl.spv build/wgsl.spv
//
// ## Por que WGSL, e por que ele é diferente dos outros três
//
// WGSL é a linguagem do WebGPU: a única das quatro deste diretório que roda
// num navegador, e a única projetada DEPOIS de SPIR-V, DXIL e Metal existirem
// — ela tem de ser traduzível para os três. Isso explica quase todas as
// escolhas de sintaxe abaixo.
//
// Mas o motivo pelo qual ele entra neste projeto é outro, e é o mais
// interessante que apareceu aqui.
//
// ## O CONTRATO DE PRECISÃO, que é o conteúdo do `KERNEL.md`
//
// O `KERNEL.md` diz que `sin` em GPU não é `sin` em CPU, e que cada API
// promete coisas diferentes. Até agora o quadro era:
//
//   | API         | contrato para `sin` em f32 |
//   |-------------|----------------------------|
//   | OpenCL      | ≤ 4 ulp                    |
//   | CUDA        | 2 ulp (`sinf`)             |
//   | GLSL / HLSL | NENHUM                     |
//
// O WGSL acrescenta um quarto, e ele é de uma ESPÉCIE diferente. Da seção
// 15.7.4.1 da especificação, "Accuracy of Concrete Floating Point
// Expressions", citada ao pé da letra:
//
//     sin(x)  —  "Absolute error at most 2^-11 when `x` is in the
//                 interval [-π, π]"
//     cos(x)  —  idem
//
// Duas diferenças, e as duas importam:
//
//   1. É um bound ABSOLUTO, não relativo. OpenCL e CUDA prometem em ULP, que
//      é proporcional à magnitude do resultado; o WGSL promete 2^-11 em termos
//      absolutos. Para `sin(x)` perto de zero, 2^-11 absoluto é uma garantia
//      MUITO mais fraca que 4 ulp — ali 4 ulp valem algo como 1e-45, e 2^-11
//      vale 0,000488.
//
//   2. É um bound COM INTERVALO. E a especificação é explícita sobre o que
//      acontece fora dele: "When the accuracy for an operation is specified
//      over an input range, the accuracy is undefined for input values outside
//      that range." Não é "pior"; é INDEFINIDA.
//
// Isso é verificável contra os dados DESTE projeto, e foi verificado: o
// `dados/gera.py` gera com `rng.uniform(-math.pi, math.pi)`, e uma medição de
// `dados/x.bin` deu **0 de 1.000.000** fora de [-π, π]. Então o bound do WGSL
// cobre 100% das entradas aqui — por coincidência, porque os dados foram
// escolhidos antes de o WGSL entrar no projeto.
//
// Com uma faixa mais larga a conclusão se inverteria: a garantia do OpenCL
// continuaria valendo em todo lugar, e a do WGSL deixaria de existir. É o
// tipo de diferença que não aparece em benchmark nenhum.
//
// E, de brinde, o WGSL é o ÚNICO dos quatro que especifica as operações
// básicas: `x + y` e `x * y` são "Correctly rounded". (`x / y` não: "2.5 ULP".)
// Este kernel usa só `*` e `+` fora das transcendentais, então o resto da
// conta tem garantia exata de arredondamento — o que GLSL e HLSL não dão.
//
// ## Este arquivo NÃO executa nesta máquina, e isso está declarado
//
// Rodar WGSL exigiria um navegador com WebGPU habilitado e um adaptador de
// GPU, ou um runtime como o wgpu com backend Vulkan — e esta máquina não tem
// driver Vulkan. O nível de verificação aqui é **compilado**, igual ao GLSL e
// ao HLSL: o `naga` valida e emite SPIR-V, e o SPIR-V é comparado com o dos
// outros dois.

// Os dois buffers.
//
// Aqui está a primeira diferença real de linguagem: em WGSL o ESPAÇO DE
// ENDEREÇAMENTO e o MODO DE ACESSO fazem parte do tipo da variável, e são
// obrigatórios. `var<storage, read>` não é uma anotação opcional como o
// `readonly` do GLSL — sem ela o programa não compila.
//
// O GLSL aceita `buffer Entrada { float x[]; }` sem `readonly`, e aí uma
// escrita acidental compila. Aqui, não: `x[i] = ...` é erro de tipo.
@group(0) @binding(0) var<storage, read>       x: array<f32>;
@group(0) @binding(1) var<storage, read_write> t: array<f32>;

// O `n`, por buffer uniforme.
//
// E aqui está a segunda: **WGSL não tem push constant.** O GLSL passa o `n`
// por `layout(push_constant)`, que no Vulkan é um caminho rápido que não
// precisa de buffer. O WGSL não tem equivalente na linguagem — a proposta
// existe, mas não está no padrão — então o caminho é um uniform buffer, que é
// exatamente o que o HLSL faz com `cbuffer`.
//
// Ou seja: nesta diferença o WGSL fica do lado do HLSL, e não do GLSL. É
// esperado que o SPIR-V do WGSL se pareça mais com o do HLSL aqui.
//
// ### E essa previsão foi MEDIDA. Ela acertou metade.
//
// O `python/compara_spirv.py` desmonta os três módulos e conta. O
// resultado:
//
//   |      | Load | Store | AccessChain | bytes |
//   |------|------|-------|-------------|-------|
//   | GLSL |   10 |     3 |           4 |  1584 |
//   | HLSL |    3 |     1 |           3 |  1304 |
//   | WGSL |    3 |     1 |           6 |  1180 |
//
// **Acertou em Load e Store:** o WGSL bate com o HLSL exatamente (3 e 1),
// contra 10 e 3 do GLSL. A previsão era que o mecanismo de passagem do `n`
// -- uniform buffer nos dois, push constant só no GLSL -- puxaria o WGSL
// para o lado do HLSL, e puxou.
//
// **Errou em AccessChain:** o WGSL emite 6, o DOBRO do HLSL e mais que o
// GLSL. E ainda assim produz o MENOR módulo dos três, 1180 bytes contra
// 1304 e 1584.
//
// Mais instruções de endereçamento e menos bytes no total não é
// contradição: `OpAccessChain` é barato, e o que o `naga` economiza está
// em outro lugar -- menos decoração, menos tipos intermediários, nomes de
// depuração que ele não emite. Mas eu não previ isso, e a linha honesta é
// essa: a previsão cobria o mecanismo de passagem e não cobria o estilo de
// endereçamento do front-end.
//
// É por isso que o movimento de dados neste projeto é MEDIDO e não
// EXIGIDO. Se o `compara_spirv.py` exigisse igualdade aqui, ele reprovaria
// três módulos que calculam exatamente a mesma coisa -- e a sequência
// aritmética, que é o que importa, é idêntica nos três:
// `Sin → Cos → FMul → FMul → FAdd`.
struct Params {
    n: u32,
};
@group(0) @binding(2) var<uniform> params: Params;

// `@workgroup_size(64)` é o `layout(local_size_x = 64)` do GLSL e o
// `[numthreads(64, 1, 1)]` do HLSL.
//
// O mesmo 64 dos outros três, de propósito: um valor diferente apareceria no
// SPIR-V como `OpExecutionMode LocalSize` e faria a comparação falhar por um
// motivo que não é o kernel.
@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
    let i: u32 = id.x;

    // O guarda, pelo mesmo motivo das outras três implementações: o número de
    // invocações é arredondado para um múltiplo do tamanho do grupo, e as
    // sobras leriam fora do buffer.
    //
    // Em WGSL isso é ainda mais necessário do que parece: ler fora de um
    // `array<f32>` de tamanho dinâmico tem comportamento definido (a
    // especificação exige que acessos fora de limites sejam contidos), mas o
    // VALOR lido não é especificado — então sem o guarda o kernel escreveria
    // lixo determinístico em vez de lixo aleatório, o que é pior de achar.
    if (i >= params.n) {
        return;
    }

    let xi: f32 = x[i];

    // A ORDEM é `sin*cos + x*x`, igual à referência em C, ao OpenCL, ao GLSL e
    // ao HLSL.
    //
    // E aqui, ao contrário dos outros dois shaders, a precisão TEM contrato
    // escrito: erro absoluto ≤ 2^-11 para `sin` e `cos` em [-π, π], e
    // arredondamento correto para `*` e `+`. Ver o cabeçalho.
    t[i] = sin(xi) * cos(xi) + xi * xi;
}
