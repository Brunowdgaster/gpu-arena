#!/usr/bin/env python3
"""gera.py — gera o vetor de entrada do kernel.

    python3 dados/gera.py            # 1.000.000 de float32 em dados/x.bin
    python3 dados/gera.py --n 1000   # um conjunto pequeno, para depurar

## Por que um arquivo binário e não um gerador em cada linguagem

Porque as sete implementações têm de receber **exatamente os mesmos bits**. Um
gerador por linguagem introduziria a diferença entre os geradores de números
pseudoaleatórios de cada uma — e aí a divergência medida seria dos geradores,
não dos kernels.

O arquivo é `float32` em **little-endian**, sem cabeçalho: é o formato que
`clEnqueueWriteBuffer` e um `fread` em C consomem direto, sem parse.

## Por que o intervalo é `[-π, π]` e não `[0, 1]`

Porque as implementações de `sin` divergem mais onde a **redução de argumento**
trabalha mais. Perto de zero, `sin(x) ≈ x` e quase toda implementação acerta;
nos extremos do intervalo, as diferenças de algoritmo aparecem.

Um conjunto em `[0, 1]` esconderia justamente a diferença que o projeto mede —
e o teste passaria dando a impressão de que as plataformas concordam mais do
que concordam.

## A semente é fixa, e isso é o contrato

`20261202`. Sem semente fixa, duas execuções compararia conjuntos diferentes, e
uma divergência não se reproduziria. O arquivo gerado é **committado** no
repositório por esse motivo: um milhão de floats são 4 MB, e a
reprodutibilidade vale os 4 MB.
"""
from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path

AQUI = Path(__file__).resolve().parent
SEMENTE = 20261202


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--n", type=int, default=1_000_000,
                    help="quantos valores (padrão 1.000.000)")
    ap.add_argument("--saida", default=None, help="caminho do .bin")
    args = ap.parse_args(argv)

    import random
    import math

    rng = random.Random(SEMENTE)

    # `random.uniform` e não `numpy`: o projeto não deve depender de numpy para
    # GERAR o dado, porque o numpy não está em todas as pontas (o programa em C
    # lê o .bin direto). Um milhão de chamadas custa menos de um segundo.
    valores = [rng.uniform(-math.pi, math.pi) for _ in range(args.n)]

    destino = Path(args.saida) if args.saida else AQUI / "x.bin"

    # `struct.pack` com `<f`: little-endian, float32 IEEE 754.
    #
    # O `<` é explícito de propósito. Sem ele, `struct` usa a ordem NATIVA da
    # máquina — e um arquivo gerado num x86 e lido num ARM daria números
    # diferentes sem nenhum erro. O projeto compara resultados numéricos entre
    # plataformas; depender da ordem de bytes do gerador seria introduzir a
    # única variável que não se quer medir.
    with open(destino, "wb") as fh:
        for v in valores:
            fh.write(struct.pack("<f", v))

    tam = destino.stat().st_size
    print(f"  {destino.name}: {args.n} float32, {tam} bytes "
          f"({tam / args.n:.0f} bytes por valor)")

    # A soma de referência, em double, impressa para o README poder citá-la
    # sem que ninguém tenha de confiar num número escrito à mão.
    #
    # Note que esta NÃO é a referência do projeto: a referência é o programa em
    # C (`c/referencia.c`), porque ele usa a mesma `libm` que o POCL usa por
    # baixo. Esta soma em Python serve de terceira opinião -- e se ela
    # divergir do C por mais que a tolerância, isso é informação.
    total = 0.0
    for v in valores:
        f = struct.unpack("<f", struct.pack("<f", v))[0]  # arredonda a float32
        total += math.sin(f) * math.cos(f) + f * f
    print(f"  soma de referência em Python (double): {total:.17g}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
