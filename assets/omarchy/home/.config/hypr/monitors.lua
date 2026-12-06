-- Scale, resolution and arrangement are set from the monitor panel in the top
-- bar, as are refresh rate and rotation, and saved for each monitor in
-- ~/.local/state/omarchy/monitors/settings. This file is for what the panel
-- doesn't cover, and it loads after Omarchy's defaults. A choice made in the
-- panel still wins for that monitor, unless the panel's choices are switched
-- off below.
--
-- See https://wiki.hypr.land/Configuring/Basics/Monitors/
-- List current monitors and supported resolutions with: hyprctl monitors all

-- Ignore the monitor panel's saved choices, so this file alone sets every
-- monitor, such as to keep the same setup in your dotfiles across machines.
-- The panel's changes then last only until Hyprland reloads. With the panel
-- off, match a monitor by its description rather than the port it's in:
-- hl.monitor({ output = "desc:Dell Inc. DELL U2723QE", mode = "preferred", position = "auto", scale = 1.5 })
-- omarchy_monitor_panel_settings = false

-- Scale every monitor without a choice of its own (Omarchy picks "auto").
-- hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1.6 })

-- GTK and XWayland scale, a whole number (Omarchy sets 2 until a scale is
-- chosen in the panel, then follows the lowest monitor scale).
-- hl.env("GDK_SCALE", "1")

-- Keep a monitor off, such as the phantom output an Apple 6K XDR can show.
-- hl.monitor({ output = "DP-3", disabled = true })

-- Run a mode the panel doesn't offer: a resolution below 1080p or of another
-- shape, a fast rate at a resolution other than the current one, or a scale
-- outside its presets.
-- hl.monitor({ output = "DP-2", mode = "2560x1440@144", position = "auto", scale = 1.5 })

-- 10-bit color.
-- hl.monitor({ output = "DP-2", mode = "preferred", position = "auto", scale = 1, bitdepth = 10 })

-- Variable refresh rate (0 = off, 1 = always, 2 = fullscreen only, 3 = fullscreen games/video).
-- hl.config({ misc = { vrr = 2 } })

-- Kept from your earlier monitors.lua, which is saved as monitors.lua.bak.1796470596.
local omarchy_gdk_scale = 1
local omarchy_monitor_scale = 1

hl.env("GDK_SCALE", tostring(omarchy_gdk_scale))
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = omarchy_monitor_scale })
-- Escalas fixas por tela: Alienware 1.25 e LG 1. As duas variáveis acima são do controle de
-- escala do Omarchy: omarchy_monitor_scale só vale para tela sem regra própria, e desde a 4.5
-- o comando grava a escala na regra com o nome da tela e põe em omarchy_gdk_scale a menor
-- escala arredondada (aqui 1). Com 2, os apps GTK do XWayland abrem com o dobro do tamanho.
-- O Alienware fica na origem 0x0 de propósito: o xdg-desktop-portal-hyprland informa toda
-- tela compartilhada na posição (0,0) (src/portals/Screencopy.cpp), e o SelfDesk (RustDesk) usa essa
-- posição para mirar o mouse. Com o eDP-1 em outro ponto, o cursor remoto caía no LG
-- (rustdesk#15731). O arranjo físico é o mesmo de antes, só a origem mudou.
-- Desde o Omarchy 4.6 o painel Display guarda escala, modo e posição de cada tela em
-- ~/.local/state/omarchy/monitors/settings, e esse arquivo vence as regras daqui (o painel
-- arrumou o eDP-1 em 256x1080 em 06/12/2026). As regras abaixo ficam para tela sem escolha no
-- painel. A origem 0x0 do SelfDesk passou para o ~/.local/bin/selfdesk-tela-unica, que põe o
-- eDP-1 em 0x0 durante a sessão; o plugin cateim.arranjo-telas (SUPER + ALT + P) saiu no mesmo dia.
-- Alienware. Escala 1.25: ocupa 2048x1152 no layout.
hl.monitor({ output = "eDP-1", mode = "2560x1440@120", position = "0x0", scale = 1.25 })
-- LG ultrawide na parede, acima do notebook (pela descrição, não pela porta HDMI-A-4).
-- Escala 1: ocupa 2560x1080. y = -1080 (altura do LG); x = -(2560 - 2048) / 2 = -256,
-- centralizado sobre o Alienware.
-- Durante uma sessão do SelfDesk o LG (e toda tela além do eDP-1) fica desligado pelo
-- ~/.local/bin/selfdesk-tela-unica (serviço de usuário): com duas telas, o cliente web erra o
-- mouse. No fim da sessão ele roda hyprctl reload, que relê este arquivo e religa as telas daqui.
hl.monitor({ output = "desc:LG Electronics LG ULTRAWIDE 0x0003B53D", mode = "2560x1080@75", position = "-256x-1080", scale = 1 })
-- O mesmo LG pelo nome da porta, para o painel Display. Desde o Omarchy 4.5 o painel liga e
-- desliga uma tela pelo nome (hl.monitor com output = "HDMI-A-4" e só disabled; Panel.qml,
-- toggleDisplay) e mantém modo, posição e escala da regra que já tem esse nome. Sem esta regra
-- ele criava uma vazia e o LG voltava à direita, a 60 Hz. A regra pela descrição continua
-- valendo se a porta mudar de nome. Testado em 05/11/2026: desligar pelo serviço ou pelo painel
-- e ligar pelo painel volta em -256x-1080 a 75 Hz. O vigia-omarchy avisa se o painel mudar.
hl.monitor({ output = "HDMI-A-4", mode = "2560x1080@75", position = "-256x-1080", scale = 1 })
-- Tela portátil (RTK FHD) na porta Thunderbolt/USB-C, à direita do Alienware. Sem regra o
-- position = "auto" a punha em 2304x0, à direita do LG (que termina em x = 2304), deixando um
-- vão de 256 px depois do Alienware (que termina em x = 2048): o mouse não passava. x = 2048
-- encosta no Alienware; y = (1152 - 1080) / 2 = 36 centraliza na altura. Regra por descrição
-- e pelo nome da porta, pelo mesmo motivo do LG (painel Display liga/desliga pelo nome).
hl.monitor({ output = "desc:Invalid Vendor Codename - RTK FHD demoset-1", mode = "1920x1080@60", position = "2048x36", scale = 1 })
hl.monitor({ output = "DP-1", mode = "1920x1080@60", position = "2048x36", scale = 1 })

