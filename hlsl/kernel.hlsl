// kernel.hlsl — o kernel do `KERNEL.md` em HLSL, como compute shader.
//
//     glslangValidator -V -D --target-env vulkan1.0 -e main \
//         -o build/hlsl.spv hlsl/kernel.hlsl
//     spirv-val build/hlsl.spv
//
// ## O `-D` é o que torna esta comparação possível
//
// O `glslangValidator` aceita **HLSL como entrada** com a flag `-D`, e emite
// SPIR-V — o mesmo formato que ele emite para GLSL.
//
// Isso permite a verificação central deste projeto sem GPU nenhuma: o mesmo
// kernel, escrito em duas linguagens diferentes, compilado para o mesmo código
// intermediário — e o intermediário **comparado**.
//
// O caminho de produção do HLSL seria o `dxc`, que emite DXIL para Direct3D.
// O `dxc` não está no apt e o DXIL não é comparável com SPIR-V, então ele
// ficaria fora da comparação — e uma linguagem fora da comparação não cumpre o
// propósito deste diretório.
//
// ## As quatro diferenças de sintaxe em relação ao GLSL
//
// Nenhuma delas muda o cálculo. Todas mudam o que se escreve, e é isso que o
// projeto mede:
//
// | | GLSL | HLSL |
// |---|---|---|
// | tamanho do grupo | `layout(local_size_x = 64) in;` | `[numthreads(64, 1, 1)]` |
// | buffer de leitura | `readonly buffer { float x[]; }` | `ByteAddressBuffer` ou `StructuredBuffer<float>` |
// | índice global | `gl_GlobalInvocationID.x` | parâmetro com semântica `SV_DispatchThreadID` |
// | constante do host | `push_constant uniform` | `cbuffer` |
//
// A terceira é a mais interessante: em GLSL o índice é uma **variável global
// embutida**; em HLSL é um **parâmetro de função com semântica declarada**. A
// segunda forma é mais explícita — a função diz de onde o valor vem — e é a
// única das quatro que muda a estrutura do código, não só o nome.

// O buffer de entrada. `StructuredBuffer<float>` é o equivalente do
// `readonly buffer` com `std430`: acesso indexado, passo de 4 bytes.
//
// `ByteAddressBuffer` seria a alternativa, e exigiria `Load(i * 4)` com o
// deslocamento em BYTES calculado à mão — uma fonte de erro que o
// `StructuredBuffer` elimina.
StructuredBuffer<float> x : register(t0);

// A saída. `RWStructuredBuffer` é o `writeonly buffer` do GLSL; o `RW` é
// obrigatório para escrita.
RWStructuredBuffer<float> t : register(u0);

// O `n`, via buffer de constantes.
//
// Em GLSL isto é `push_constant`, que o Vulkan passa num caminho rápido. O
// HLSL não tem push constant na linguagem: o `glslangValidator` mapeia
// `cbuffer` para um uniform block, e é por isso que o SPIR-V dos dois difere
// aqui — uma diferença de **mecanismo de passagem**, não de cálculo.
//
// O `python/compara_spirv.py` normaliza essa diferença de propósito, e a
// justificativa está lá: comparar o mecanismo de uniform seria comparar o
// modelo de binding do Vulkan, não o kernel.
cbuffer Params : register(b0)
{
    uint n;
};

// `[numthreads(64, 1, 1)]` é o `layout(local_size_x = 64)` do GLSL.
//
// O mesmo 64, de propósito: um valor diferente apareceria no SPIR-V como
// `OpExecutionMode LocalSize` e faria a comparação falhar por um motivo que
// não é o kernel.
[numthreads(64, 1, 1)]
void main(uint3 id : SV_DispatchThreadID)
{
    const uint i = id.x;

    // O guarda, pelo mesmo motivo das outras duas implementações: o número de
    // invocações é arredondado para um múltiplo do tamanho do grupo, e as
    // sobras leriam fora do buffer.
    if (i >= n) {
        return;
    }

    const float xi = x[i];

    // A ORDEM é `sin*cos + x*x`, igual à referência em C, ao OpenCL e ao GLSL.
    //
    // E o HLSL tem o mesmo silêncio do GLSL sobre precisão: a especificação
    // não dá limite de erro para `sin`. Então este arquivo também é verificado
    // por COMPILAÇÃO, nunca por valor numérico.
    t[i] = sin(xi) * cos(xi) + xi * xi;
}
