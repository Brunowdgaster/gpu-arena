#!/usr/bin/env bash
# verifica.sh — a suíte do p06-gpu-arena.
#
#     ./verifica.sh              tudo
#     ./verifica.sh --pequeno    com 10 mil valores em vez de 1 milhão
#
# ## Os três níveis de verificação, que NÃO se misturam
#
# Esta máquina é um i5-8250U sem GPU dedicada. O projeto não finge o contrário:
# ele separa o que pode ser **executado** do que pode ser **compilado**, e
# nunca apresenta um como o outro.
#
#   * **executado** — OpenCL, via POCL, na CPU. O resultado numérico é
#     comparado com a referência em C, com tolerância derivada dos 4 ulp que o
#     OpenCL garante para `sin`;
#   * **compilado** — GLSL, HLSL e WGSL, compilados para SPIR-V e comparados
#     entre si. É comparação de CÓDIGO, não de número;
#   * **bloqueado** — CUDA, Triton e Metal. Declaradas no `KERNEL.md`, e não
#     verificadas aqui porque exigem hardware que esta máquina não tem.
#
# Nenhum número de tempo sai desta suíte. Medir desempenho de um kernel de GPU
# rodando em CPU mediria o POCL.
set -uo pipefail
cd "$(dirname "$0")"

# O `naga` vem de `cargo install naga-cli` e fica em ~/.cargo/bin, que NÃO
# está no PATH de um bash não-interativo. Sem esta linha a suíte pularia o
# WGSL numa máquina onde ele está instalado — e um "pulado" por motivo errado
# é pior que uma falha, porque parece uma decisão.
PATH="$HOME/.cargo/bin:$PATH"

OK=0
FALHOU=0
PULADO=0

# P06_EXIGE=1 transforma todo "pulado" em FALHA.
#
# Local, pular é razoável: nem toda máquina tem POCL ou glslang. No CI, pular é
# PERIGOSO — a suíte passaria verde tendo verificado nada, e o log esconderia
# isso entre os `ok`.
EXIGE="${P06_EXIGE:-0}"

verde()    { printf '\033[32m%s\033[0m' "$1"; }
vermelho() { printf '\033[31m%s\033[0m' "$1"; }
cinza()    { printf '\033[90m%s\033[0m' "$1"; }

passa() { printf '  %s    %s\n' "$(verde ok)" "$1"; OK=$((OK+1)); }
falha() { printf '  %s %s\n' "$(vermelho FALHA)" "$1"; FALHOU=$((FALHOU+1)); }
pula() {
    if [ "$EXIGE" = "1" ]; then
        printf '  %s  %s\n' "$(vermelho FALHA)" "$1 (P06_EXIGE=1)"
        FALHOU=$((FALHOU+1))
    else
        printf '  %s  %s\n' "$(cinza pulado)" "$1"
        PULADO=$((PULADO+1))
    fi
}
secao() { printf '\n%s\n' "$(cinza "$1")"; }
tem()   { command -v "$1" >/dev/null 2>&1; }

DADOS="dados/x.bin"
[ "${1:-}" = '--pequeno' ] && DADOS="dados/x_pequeno.bin"

mkdir -p build

printf '\n%s\n' '=============================================================='
printf '%s\n'   'gpu-arena — o mesmo kernel, executado onde dá e compilado'
printf '%s\n'   '=============================================================='

# ---------------------------------------------------------------------------
secao 'o conjunto de entrada'

if [ ! -f "$DADOS" ]; then
    if ! tem python3; then
        pula "python3 ausente: não consigo gerar $DADOS"
    else
        n=1000000
        [ "$DADOS" = "dados/x_pequeno.bin" ] && n=10000
        python3 dados/gera.py --n "$n" --saida "$DADOS" >/dev/null 2>&1
    fi
fi

if [ -f "$DADOS" ]; then
    bytes=$(stat -c%s "$DADOS")
    # O tamanho TEM de ser múltiplo de 4: o arquivo é float32 sem cabeçalho, e
    # um resto indicaria truncamento. Sem esta checagem, a referência em C
    # falharia com "nao e multiplo de 4" e a suíte diria "o C falhou" — um
    # sintoma a uma camada da causa.
    if [ $((bytes % 4)) -eq 0 ]; then
        passa "$DADOS: $((bytes / 4)) float32, $bytes bytes"
    else
        falha "$DADOS tem $bytes bytes, que não é múltiplo de 4"
    fi
else
    falha "não há $DADOS e não consegui gerar"
fi

# ---------------------------------------------------------------------------
secao 'nível EXECUTADO — a referência em C e o OpenCL na mesma libm'

if ! tem gcc; then
    pula 'gcc ausente'
    pula 'OpenCL contra a referência'
else
    # `-Wall -Wextra` e a saída tem de ser VAZIA. Um aviso num programa que
    # calcula ponto flutuante é um aviso sobre o cálculo.
    avisos=$(gcc -O2 -Wall -Wextra -o build/referencia c/referencia.c -lm 2>&1)
    if [ -n "$avisos" ]; then
        falha 'a referência em C não compila limpo'
        printf '%s\n' "$avisos" | sed 's/^/        /' | head -6
    else
        passa 'a referência em C compila sem um único aviso'
    fi

    if [ ! -x build/referencia ] || [ ! -f "$DADOS" ]; then
        pula 'a referência não rodou'
    else
        REF=$(./build/referencia "$DADOS" | grep '^soma=' | cut -d= -f2)
        printf '        referência (C, sinf): %s\n' "$REF"

        if ! tem clinfo; then
            pula 'OpenCL ausente (pacote pocl-opencl-icd)'
        else
            avisos=$(gcc -O2 -Wall -Wextra -o build/host_opencl \
                         c/host_opencl.c -lOpenCL -lm 2>&1)
            if [ -n "$avisos" ]; then
                falha 'o host OpenCL não compila limpo'
                printf '%s\n' "$avisos" | sed 's/^/        /' | head -6
            else
                passa 'o host OpenCL compila sem um único aviso'
            fi

            # O retorno capturado ANTES de qualquer cano: medir `$?` depois de
            # um `| grep` mede o grep. Esse erro já apareceu três vezes neste
            # portfólio.
            saida=$(./build/host_opencl "$DADOS" opencl/kernel.cl 2>&1); ret=$?
            if [ $ret -ne 0 ]; then
                falha "o kernel OpenCL não rodou (retorno $ret)"
                printf '%s\n' "$saida" | sed 's/^/        /' | head -8
            else
                printf '%s\n' "$saida" | grep -E '^(plataforma|dispositivo)=' \
                    | sed 's/^/        /'
                CL=$(printf '%s' "$saida" | grep '^soma=' | cut -d= -f2)
                printf '        OpenCL (POCL, CPU):   %s\n' "$CL"

                # A TOLERÂNCIA, e de onde ela vem.
                #
                # 1e-5 não é um número escolhido até o teste passar: o OpenCL
                # garante <= 4 ulp para `sin` em float, e 4 ulp de float são
                # ~4,8e-7 relativo. Somando um milhão de termos em double, o
                # erro relativo da soma fica abaixo disso — então 1e-5 tem
                # mais de uma ordem de folga sobre o limite do contrato.
                #
                # Medido nesta máquina: 1,9e-10, que é quatro ordens ABAIXO da
                # tolerância. Se um dia chegar perto de 1e-5, o kernel ou o
                # POCL mudaram.
                python3 - "$REF" "$CL" <<'PY'
import sys
r, c = float(sys.argv[1]), float(sys.argv[2])
rel = abs(r - c) / abs(r)
print(f"        erro relativo:        {rel:.3e}   (tolerância 1e-5)")
sys.exit(0 if rel <= 1e-5 else 1)
PY
                if [ $? -eq 0 ]; then
                    passa 'o OpenCL bate com a referência dentro da tolerância'
                else
                    falha 'o OpenCL divergiu acima de 1e-5'
                fi
            fi
        fi
    fi
fi

# ---------------------------------------------------------------------------
secao 'nível COMPILADO — GLSL, HLSL e WGSL para o mesmo SPIR-V'

if ! tem glslangValidator; then
    pula 'glslangValidator ausente (pacote glslang-tools)'
    pula 'a comparação de SPIR-V'
else
    erro=0

    # Os três arquivos TÊM de existir, e isto é um teste e não formalidade.
    #
    # O `KERNEL.md` listou "GLSL, HLSL, WGSL" no nível *compilado* desde o
    # primeiro commit do projeto (d171db9) -- e o diretório `wgsl/` não
    # existia. A promessa viveu meses sem nada que a conferisse.
    #
    # Agora confere: se um kernel sumir, a suíte falha dizendo qual.
    for fonte in glsl/kernel.comp hlsl/kernel.hlsl wgsl/kernel.wgsl; do
        if [ ! -s "$fonte" ]; then
            falha "$fonte não existe — o KERNEL.md promete os três"
            erro=1
        fi
    done
    if ! glslangValidator -V --target-env vulkan1.0 \
             -o build/glsl.spv glsl/kernel.comp >/dev/null 2>&1; then
        falha 'o GLSL não compilou para SPIR-V'
        erro=1
    fi

    # `-S comp` é OBRIGATÓRIO para HLSL, e descobri isso falhando: o
    # `glslangValidator` classifica o estágio pela EXTENSÃO do arquivo
    # (`.comp`, `.vert`, ...), e `.hlsl` não diz nada a ele. Sem a flag, ele
    # imprime o texto de uso inteiro — uma mensagem que não menciona estágio.
    if ! glslangValidator -V -D -S comp --target-env vulkan1.0 -e main \
             -o build/hlsl.spv hlsl/kernel.hlsl >/dev/null 2>&1; then
        falha 'o HLSL não compilou para SPIR-V'
        erro=1
    fi

    # O WGSL vai pelo `naga`, o compilador de referência do WebGPU -- o
    # mesmo que o Firefox e o wgpu usam. O `glslangValidator` NÃO aceita
    # WGSL, então esta é a única linguagem do diretório com ferramenta
    # própria, e a única que não vem do apt.
    tem_wgsl=0
    if ! tem naga; then
        pula 'naga ausente: cargo install naga-cli --locked'
    elif ! naga wgsl/kernel.wgsl build/wgsl.spv >/dev/null 2>&1; then
        falha 'o WGSL não compilou para SPIR-V'
        erro=1
    else
        tem_wgsl=1
    fi

    # A lista de módulos, montada UMA vez e usada nos dois passos abaixo.
    mods="build/glsl.spv build/hlsl.spv"
    [ $tem_wgsl -eq 1 ] && mods="$mods build/wgsl.spv"
    n_mods=$(printf '%s
' $mods | wc -l)

    if [ $erro -eq 0 ]; then
        tam=$(for m in $mods; do printf '%s %s B, ' "$(basename $m .spv)" "$(stat -c%s $m)"; done)
        passa "os $n_mods compilam: ${tam%, }"
    fi

    if ! tem spirv-val; then
        pula 'spirv-val ausente (pacote spirv-tools)'
    elif [ $erro -eq 0 ]; then
        invalido=0
        for m in $mods; do
            spirv-val "$m" >/dev/null 2>&1 || invalido=1
        done
        if [ $invalido -eq 0 ]; then
            passa "os $n_mods módulos SPIR-V são válidos"
        else
            falha 'algum módulo SPIR-V é inválido'
        fi
    fi

    if ! tem spirv-dis; then
        pula 'spirv-dis ausente: não posso comparar'
    elif [ $erro -eq 0 ]; then
        saida=$(python3 python/compara_spirv.py $mods 2>&1)
        ret=$?
        printf '%s\n' "$saida" | grep -E '^  (ok|FALHA)|^         (glsl|hlsl|wgsl) ' \
            | sed 's/^/    /'
        if [ $ret -eq 0 ]; then
            passa "o cálculo é o mesmo nas $n_mods linguagens"
        else
            falha 'o cálculo difere entre as linguagens'
            printf '%s\n' "$saida" | sed 's/^/        /' | tail -8
        fi
    fi
fi

# ---------------------------------------------------------------------------
secao 'nível BLOQUEADO — o que esta máquina não faz'

# Isto não é um teste: é uma declaração verificável.
#
# Se um dia houver GPU NVIDIA, o `nvcc` aparece e esta linha muda. Imprimi-la
# aqui impede que a ausência seja descoberta por quem conta as pastas.
for ferramenta in nvcc; do
    if tem "$ferramenta"; then
        printf '  %s  %s\n' "$(cinza 'nota')" \
            "$ferramenta EXISTE agora: o CUDA pode entrar como compilado-não-executado"
    else
        printf '  %s  %s\n' "$(cinza 'declarado')" \
            "CUDA/Triton exigem GPU NVIDIA; Metal exige macOS — ver KERNEL.md"
    fi
done

printf '\n%s\n' '=============================================================='
resumo="$(verde "$OK") passaram, $FALHOU falharam"
[ "$PULADO" -gt 0 ] && resumo="$resumo, $(cinza "$PULADO") pulado(s)"
printf '  %s\n' "$resumo"
printf '%s\n\n' '=============================================================='

[ "$FALHOU" -eq 0 ]
