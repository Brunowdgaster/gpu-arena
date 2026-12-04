#!/usr/bin/env python3
"""compara_spirv.py — compara o SPIR-V gerado por GLSL e por HLSL.

    python3 python/compara_spirv.py build/glsl.spv build/hlsl.spv

## O que é comparado, e o que NÃO é

Comparar os bytes dos dois arquivos não serviria: SPIR-V numera os resultados
com IDs que o compilador escolhe, e dois módulos equivalentes podem ter
numeração completamente diferente. Medido neste projeto: o GLSL terminou com
`Bound: 59` e o HLSL com `Bound: 99` para o **mesmo** kernel.

Então a comparação é em três níveis, e cada um tem um critério próprio:

| nível | critério | por quê |
|---|---|---|
| **o conjunto de instruções estendidas** | tem de ser o mesmo | se um usasse `GLSL.std.450 Sin` e o outro uma aproximação própria, o cálculo seria outro |
| **a sequência aritmética** | tem de ser **idêntica** | é o cálculo. `Sin, Cos, FMul, FMul, FAdd` na mesma ordem |
| **o movimento de dados** | **medido, não exigido** | quantos `OpLoad` cada um emite é decisão do front-end, não do kernel |

A terceira linha é a mais importante deste arquivo, e foi o que a primeira
execução revelou: os dois front-ends emitem o **mesmo** cálculo com
**quantidades diferentes** de carregamento. Exigir igualdade ali reprovaria dois
módulos corretos.

## E por que nenhum dos dois é compilado com `-O`

Porque o otimizador do `glslangValidator` (via SPIRV-Tools) normalizaria
justamente a diferença de movimento de dados — e aí a comparação diria que os
dois são iguais, escondendo que os front-ends decidem diferente.

Comparar o código **não otimizado** mostra o que cada compilador *gera*;
comparar o otimizado mostraria o que o otimizador *converge*. As duas
perguntas são válidas, e esta é a primeira.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

# As instruções que CONSTITUEM o cálculo. A ordem delas é o contrato.
#
# `OpExtInst` entra com o nome da função (Sin, Cos, ...), porque é por ele que
# as funções transcendentais aparecem em SPIR-V — não há `OpSin`.
ARITMETICAS = re.compile(
    r"\bOp(?:ExtInst\s+%\w+\s+%\d+\s+(\w+)|(FMul|FAdd|FSub|FDiv|FNegate|"
    r"FOrdLessThan|FOrdGreaterThan))\b"
)

# As instruções de MOVIMENTO, contadas e não exigidas.
MOVIMENTO = re.compile(r"\bOp(Load|Store|AccessChain)\b")


def desmonta(caminho: Path) -> str:
    """Chama `spirv-dis` e devolve o texto."""
    try:
        r = subprocess.run(["spirv-dis", str(caminho)],
                           capture_output=True, text=True, check=False)
    except FileNotFoundError:
        print("spirv-dis ausente (pacote spirv-tools)", file=sys.stderr)
        raise SystemExit(127)
    if r.returncode != 0:
        print(f"spirv-dis falhou em {caminho}: {r.stderr.strip()[:200]}",
              file=sys.stderr)
        raise SystemExit(1)
    return r.stdout


def sequencia_aritmetica(txt: str) -> list[str]:
    """A sequência de operações de cálculo, na ordem em que aparecem."""
    saida = []
    for m in ARITMETICAS.finditer(txt):
        saida.append(m.group(1) or m.group(2))
    return saida


def conta_movimento(txt: str) -> dict[str, int]:
    d = {"Load": 0, "Store": 0, "AccessChain": 0}
    for m in MOVIMENTO.finditer(txt):
        d[m.group(1)] += 1
    return d


def conjuntos_estendidos(txt: str) -> set[str]:
    """Quais conjuntos de instruções estendidas o módulo importa."""
    return set(re.findall(r'OpExtInstImport\s+"([^"]+)"', txt))


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("modulos", nargs="+", metavar="MODULO.spv",
                    help="dois ou mais .spv; o PRIMEIRO e a referencia "
                         "(por convencao, o GLSL)")
    args = ap.parse_args(argv)

    if len(args.modulos) < 2:
        print("preciso de pelo menos dois modulos para comparar",
              file=sys.stderr)
        return 2

    caminhos = [Path(m) for m in args.modulos]
    for c in caminhos:
        if not c.exists():
            print(f"falta {c}: rode bash verifica.sh para gerar", file=sys.stderr)
            return 1

    textos = [desmonta(c) for c in caminhos]
    ca, ta = caminhos[0], textos[0]
    falhas = 0

    print()
    print("SPIR-V: " + "  contra  ".join(
        f"{c.name} ({c.stat().st_size} B)" for c in caminhos))
    print()

    # ------------------------------------------------- 1. conjunto estendido
    conjuntos = [conjuntos_estendidos(t) for t in textos]
    ea = conjuntos[0]
    if all(c == ea for c in conjuntos) and "GLSL.std.450" in ea:
        print(f"  ok     os {len(caminhos)} importam {', '.join(sorted(ea))}")
        print("         — então `Sin` e `Cos` são a MESMA função em todos")
    elif not all(c == ea for c in conjuntos):
        print("  FALHA  conjuntos de instruções estendidas diferentes:")
        for c, ce in zip(caminhos, conjuntos):
            print(f"         {c.stem:<14} {sorted(ce)}")
        print("         se um usa uma aproximação própria, o cálculo é outro")
        falhas += 1
    else:
        print(f"  FALHA  nenhum importa GLSL.std.450: {sorted(ea)}")
        falhas += 1

    # ------------------------------------------------ 2. sequência de cálculo
    sequencias = [sequencia_aritmetica(t) for t in textos]
    sa = sequencias[0]
    if all(x == sa for x in sequencias):
        print(f"  ok     a sequência aritmética é IDÊNTICA nos "
              f"{len(caminhos)}: {' → '.join(sa)}")
    else:
        print("  FALHA  a sequência aritmética difere:")
        for c, seq in zip(caminhos, sequencias):
            print(f"         {c.stem:<14} {' → '.join(seq)}")
        falhas += 1

    # As duas têm de conter Sin e Cos. Isto é separado da comparação acima de
    # propósito: se as duas emitissem a MESMA sequência errada -- sem `Sin`,
    # por exemplo, porque o compilador dobrou uma constante -- o teste anterior
    # passaria e este falharia.
    #
    # É a lição que este portfólio registrou: dois lados concordando não é
    # verificação quando os dois saem da mesma premissa.
    for c, seq in zip(caminhos, sequencias):
        nome = c.stem
        if "Sin" in seq and "Cos" in seq:
            continue
        print(f"  FALHA  {nome} não contém Sin e Cos: {seq}")
        print("         o cálculo do KERNEL.md não está no módulo")
        falhas += 1

    # ------------------------------------------------- 3. movimento de dados
    #
    # MEDIDO, não exigido. Ver o cabeçalho.
    movimentos = [conta_movimento(t) for t in textos]
    print()
    print("  movimento de dados (medido, não exigido):")
    print(f"         {'':14} {'Load':>6} {'Store':>6} {'AccessChain':>12}")
    for c, m in zip(caminhos, movimentos):
        print(f"         {c.stem:<14} {m['Load']:>6} {m['Store']:>6} "
              f"{m['AccessChain']:>12}")

    if any(m != movimentos[0] for m in movimentos[1:]):
        print()
        print("         Os front-ends emitem o MESMO cálculo com")
        print("         quantidades diferentes de carregamento. Exigir")
        print("         igualdade aqui reprovaria módulos corretos —")
        print("         por isso este nível é medido e não verificado.")

    print()
    if falhas:
        print(f"  {falhas} divergência(s) no que importa.")
    else:
        print(f"  O cálculo é o mesmo nas {len(caminhos)} linguagens.")
    print()
    return 1 if falhas else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
