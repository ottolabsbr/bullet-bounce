# 🧭 COMENTÁRIO MESTRE — Bullet Bounce

> **O que é isto?** É o mapa-múndi do projeto: o passo a passo de tudo que foi
> criado e feito, em ordem. Sempre que uma funcionalidade nova entra (ou uma é
> consertada), **esta lista é atualizada**. Se você é iniciante, leia do começo
> ao fim: ele conta a história de como o jogo foi construído tijolo por tijolo.
>
> **Regra de ouro:** todo commit que muda o jogo deve atualizar a seção
> "Histórico" aqui embaixo. Este arquivo é a fonte da verdade do "já fizemos o quê".

---

## 🎮 O que é o jogo, em uma frase

Um FPS (jogo de tiro em primeira pessoa) onde **você não mira no inimigo — mira
na parede que leva a bala até ele**. Cada bala quica (ricocheteia) nas superfícies
duras como uma bolinha de gude quicando no chão, e você precisa "pensar como
bilhar" para acertar quem está atrás da curva.

**Analogia do dia a dia:** imagine que você está num corredor de espelhos e quer
entregar uma bala de papel a alguém que está de costas. Você não consegue mirar
direto (a parede bloqueia), mas se jogar a bala no espelho lateral ela quica e
acerta a pessoa. É exatamente isso o jogo — só que com balas de verdade e
superfícies de concreto, metal, pedra e madeira.

---

## 🧠 Conceitos que todo iniciante precisa saber antes de ler o código

| Conceito | O que é | Analogia do dia a dia |
|----------|---------|-----------------------|
| **Servidor** | O "cérebro" do jogo, que roda na nuvem da Roblox. É ele quem manda. | O árbitro de um jogo: nenhuma decisão vale sem ele. |
| **Cliente** | O que roda no PC/celular de cada jogador. Envia pedidos, mostra gráficos. | O jogador que grita "quero atirar!" pro árbitro. |
| **Autoridade do servidor** | O cliente *pede*, o servidor *decide*. Nunca confie no cliente. | Você pede um sorvete, mas quem entrega (e cobra) é a loja. |
| **RemoteEvent** | O "teléfone" cliente↔servidor. | O interfone entre a casa do jogador e a central. |
| **Ricochete** | A bala bate numa superfície dura e muda de direção. | Bolinha de gude quicando na parede. |
| **Humanoid** | O objeto do Roblox que representa a "vida e corpo" do personagem. | A boneca que temHealth, pulo e andar. |
| **ReplicatedStorage** | uma "mochila compartilhada" entre servidor e todos os clientes. | A lousa da escola: todos podem ler. |
| **ServerScriptService** | A sala onde só o servidor mexe. | O escritório do diretor: só o diretor entra. |

---

## 🏗️ A arquitetura em 3 camadas (como uma casa)

```text
src/
├── shared/   → a "planta" que servidor e cliente leem juntos (Regras, tipos, configs)
├── server/   → o "escritório do diretor" (toda a lógica que manda: tiros, vida, fases)
└── client/   → a "casa do jogador" (HUD, controles, efeitos visuais, sons)
```

- **shared/** = regras que os dois lados precisam concordar (dano de cada arma, tipos).
- **server/** = a verdade. Tiros, dano, cura, morte, vitória: tudo decidido aqui.
- **client/** = aAppearance. O que o jogador vê e ouve, e como ele controla.

> **Por que separar?** Se tudo ficasse no cliente, um trapaceiro mudaria a vida
> dele para 9999. Separando, o servidor é quem decide a vida — o cliente só
> *mostra*. Igualzinho a um videogame online: o seu console mostra a vida, mas
> quem guarda a vida real é o servidor.

---

## 📜 Histórico — o passo a passo do que foi criado

### Sprint 1 — Fundação (o alicerce)
- **Rojo** configurado (ferramenta que transforma pasta `src/` em jogo Roblox).
- `RicochetCalculator`: a matemática do quique (ângulo de incidência = ângulo de reflexão).
- `WeaponConfig`: dano, cadência e pente de cada arma.
- `ProjectileService` + `AntiCheat`: o servidor simula o tiro e vigia trapaças.
- Traçantes (o rastro brilhante da bala).

### Sprint 2 — Combate (o tiro de verdade)
- HUD dinâmico, munição autoritativa (o servidor conta as balas), recarga automática.
- Feedback de dano (a tela tinge de vermelho quando você leva tiro).
- Controles teclado/mouse, touch (celular) e gamepad.

### Sprint 3 — Mapa e polimento (o cenário)
- Arena **"The Three Lanes"** (três corredores) com superfícies etiquetadas:
  concreto/metal/pedra **ricocheteiam**, madeira/terra **absorvem** a bala.
- Som diferente por material (metal tem "tin", madeira tem "tuc").
- Balanceamento validado: 1–2 tiros por abate.

### Sprint 4 — Modos e lançamento (a partida)
- Modo **FFA** (Free-For-All, "todos contra todos") até 12 jogadores.
- Ciclo de vida manual: spawn seguro, respawn em 3s, **sem regeneração** de vida.
- Placar K/D (abates/mortes) + kill feed + vitória (25 abates ou fim do tempo).
- Anti-cheat reforçado. **Publicado em 28/12/2026.**

### Sprint 5 — Armas visuais e polimento (dar rosto às armas)
- 4 armas estilizadas construídas em código (`WeaponVisuals`), 100% inertes
  (não bloqueiam balas — a balística é intacta).
- A bala agora **sai do cano** da arma (e não da câmera) e os traçantes viraram
  projéteis móveis com rastro curto.
- Troca de arma: teclas `1`–`4`, botão direito (ciclo), gamepad e barra visível no HUD.
- Polimento visual da arena (faixas, luminárias, `BloomEffect` = brilho).

### Sprint 6 — Atmosfera, granada e cubos de velocidade (dar vida ao mundo)
- **Vaga-lumes** na arena (12 emissores de partículas, sem asset externo).
- **Granada de chiclete arco-íris** (`GrenadeService` + remoto `RequestGrenade`):
  tecla `G` arremessa uma granada que quica, pinta o chão de chiclete e deixa as
  vítimas **lentas**. Dano em área com knockback. Cooldown de 4s no servidor.
- **Cubos azuis de velocidade** (`SpeedCubeService`): encostar dá boost (WalkSpeed 72)
  por 10s com rastro azul; o cubo reaparece em outro lugar.
- Balas com personalidade por arma (esfera, pellet, bolt...).

### Sprint 7 — Armas especiais (ShrinkRay + Freeze)
- **Raio Encolhedor (ShrinkRay)**: encolhe a vítima (0,25×) e a deixa lenta por 6s.
- **Freeze (FreezeGun)**: congela a vítima no lugar por 5s (bloco de gelo,
  WalkSpeed/JumpPower zerados). Expira, é limpo na morte e ao trocar de efeito.
- `StatusEffectService`: cuida desses efeitos de forma autoritativa e sem "vazar"
  instâncias (o gelo some certinho).
- 6 armas no total (teclas `1`–`6`).

### Sprint 8 — Cubos vermelhos de vida (curar de verdade)
- **Cubos vermelhos** (`HealthCubeService`): encostar cura 25% do `MaxHealth`
  (teto no máximo; quem está com vida cheia não consome). Reaparecem em outro lugar.
- **Correção do anti-regen**: `LifecycleService.authorizeHeal` autoriza exatamente
  a cura dos cubos, sem liberar regeneração geral (regra do jogo: sem regen).

### Agora — HUD limpo, botão de granada e Freeze (commit `350292a`)
- Removidos os textos de dica atrás/acima da barra (`SpecialHint`/`GrenadeHint`):
  agora a barra tem **só os botões**, com atalho e nome curtos dentro de cada slot.
- **Botão de granada** na barra (slot `G`), disparando a mesma granada do `G`/`ButtonX`.
- `BalloonGun`/`Canhão Balão` renomeado para **FreezeGun / Freeze** (modelo criogênico).
- Verificado no Studio: suite de armas **45/45**, cubos de vida **23/23**,
  cubos de velocidade **28/28**, console limpo. Place salvo no Team Create (v22).

### README padronizado + crédito (commit `bac3b49`)
- README reescrito no padrão do repo modelo `devtiagoabreu/pdmtextil`: badges,
  Visão geral, Funcionalidades, Stack, Estrutura, Testes, Desenvolvimento.
- **Licença MIT — © 2026 Tiago de Abreu** e Créditos com badges GitHub/LinkedIn.

---

## 🔁 Como rodar e testar (receita de bolo)

```powershell
# 1. Validar a sintaxe de tudo (não builda direto no place publicado!)
rojo build --output build/check.rbxlx

# 2. Abrir o place no Studio e injetar o código via Studio MCP (ver .skills/)
# 3. Rodar as suítes de teste em Solo Play (runner real + StringValue)
# 4. Limpar runner/report ANTES de salvar (nunca salvar com artefatos de teste)
```

Suítes de regressão (todas verdes):

| Suite | O que cobre | Resultado |
|-------|-------------|-----------|
| `dev/sprint7-weapons-test.luau` | 6 armas, Encolhedor, Freeze, trocas, morte/respawn | 45/45 |
| `dev/health-cube-test.luau` | Cubos vermelhos + anti-regen | 23/23 |
| `dev/speed-cube-test.luau` | Cubos azuis, boost, respawn | 28/28 |

---

## 📌 Regras do projeto (sempre válidas)

1. **Servidor é a autoridade.** Cliente só pede; servidor decide e valida.
2. **Sem regeneração de vida.** A cura só vem dos cubos vermelhos (via `authorizeHeal`).
3. **Commits em Conventional Commits (PT) + push em todo commit.**
4. **Código Luau com `--!strict`.**
5. **Nunca salvar o place com runner/report de teste** dentro.
6. **Este comentário mestre é atualizado a cada entrega.**

---

*Última atualização: 31/12/2026 — após `bac3b49` (README padronizado + crédito).*
