#!/bin/sh
# =============================================================================
# verifica-topologia.sh - diz o que da pagina Topologia esta instalado, o que
# falta e por que o grafo pode estar vazio.
#
# Uso, como lpar2rrd (ou stor2rrd):
#     sh verifica-topologia.sh
#     sh verifica-topologia.sh --corrigir     # ajusta permissoes e forca o menu
#
# INPUTDIR=/caminho sh verifica-topologia.sh   se nao for o padrao
# =============================================================================
set -u
CORRIGIR=0
[ "${1:-}" = "--corrigir" ] && CORRIGIR=1

INPUTDIR=${INPUTDIR:-}
if [ -z "$INPUTDIR" ]; then
  for d in /home/lpar2rrd/lpar2rrd /home/stor2rrd/stor2rrd; do
    [ -d "$d/bin" ] && INPUTDIR=$d && break
  done
fi
[ -n "$INPUTDIR" ] && [ -d "$INPUTDIR/bin" ] || {
  echo "nao achei a instalacao. Use: INPUTDIR=/caminho sh $0"; exit 1; }

FALTA=0
ok()    { printf "  [ ok ]  %s\n" "$1"; }
falta() { printf "  [FALTA] %s\n" "$1"; FALTA=$((FALTA+1)); }
aviso() { printf "  [ !! ]  %s\n" "$1"; }

echo "=========================================================="
echo " Topologia em $INPUTDIR"
echo "=========================================================="
echo
echo "-- arquivos --"
for f in html/topologia.html \
         topology/bin/topo-build.py topology/bin/topo-inventory.py \
         topology/bin/topo-db.py topology/bin/lpar2rrd.py \
         topology/bin/user_script_topology.sh \
         topology/cgi/topology_cgi.pl bin/user_script_topology.sh; do
  [ -f "$INPUTDIR/$f" ] && ok "$f" || falta "$f"
done
for d in lpar2rrd-cgi stor2rrd-cgi; do
  [ -d "$INPUTDIR/$d" ] || continue
  [ -f "$INPUTDIR/$d/topology.sh" ] && ok "$d/topology.sh" || falta "$d/topology.sh"
done

# Uma copia de instalacao que nao pegue deixa o gancho da versao anterior no
# lugar sem nada na saida a dizer: o log continua a sair com as mensagens
# antigas e parece que a correcao nao funcionou. A versao esta no proprio
# script desde 2026-10-08; a ausencia dela e, por si, a resposta.
G="$INPUTDIR/topology/bin/user_script_topology.sh"
if [ -f "$G" ]; then
  v=$(sed -n 's/^VERSAO="\(.*\)"/\1/p' "$G" | head -1)
  if [ -n "$v" ]; then
    ok "gancho da coleta: versao $v"
  else
    falta "gancho da coleta sem versao - e anterior a 2026-10-08, reinstale com apply.sh --add-topology"
  fi
fi

echo
echo "-- o grafo tem dados? --"
JS=""
for c in "$INPUTDIR/topology/topologia.json"; do
  [ -f "$c" ] || continue
  JS=$c
  n=$(tr -d ' \n' < "$c" | sed 's/.*"nodes":\[\([^]]*\)\].*/\1/' | tr ',' '\n' | grep -c '"id"' 2>/dev/null)
  tam=$(wc -c < "$c")
  if [ "$tam" -le 40 ]; then
    aviso "$(basename "$(dirname "$c")")/topologia.json: $tam bytes - grafo VAZIO"
  else
    ok "$(basename "$(dirname "$c")")/topologia.json: $tam bytes, ~$n no(s)"
  fi
done
[ -n "$JS" ] || falta "topologia.json (nenhum)"
# copia publica = qualquer usuario autenticado le o mapa, fora da ACL
for c in "$INPUTDIR/html/topologia.json" "$INPUTDIR/www/topologia.json"; do
  [ -e "$c" ] || continue
  falta "copia publica do mapa: ${c#$INPUTDIR/} (legivel por qualquer usuario, fora da ACL). Remova: rm -f $c"
done
if [ -f "$INPUTDIR/html/topologia.html" ] && grep -q 'topologia\.json?t=' "$INPUTDIR/html/topologia.html"; then
  falta "html/topologia.html ainda busca o mapa como arquivo estatico: reinstale com apply.sh"
fi

echo
echo "-- python: os coletores precisam de python3 --"
ACHOU=""
for c in ${TOPO_PY:-} python3 /usr/bin/python3 /opt/freeware/bin/python3 \
         /opt/rh/rh-python36/root/usr/bin/python3 python; do
  command -v "$c" >/dev/null 2>&1 || continue
  v=$("$c" -c 'import sys;print("%d.%d"%sys.version_info[:2])' 2>/dev/null)
  maior=$("$c" -c 'import sys;sys.exit(0 if sys.version_info[0]>=3 else 1)' 2>/dev/null && echo sim || echo nao)
  if [ "$maior" = sim ]; then
    CAMINHO=$(command -v "$c")
    ok "$c = $v  em $CAMINHO"; ACHOU=$CAMINHO; break
  else
    aviso "$c = $v  (NAO serve: os scripts exigem 3.x)"
  fi
done
if [ -z "$ACHOU" ]; then
  falta "python3 - e por isto que o grafo fica vazio"
  echo
  echo "        O gancho bin/user_script_topology.sh procura python3, nao acha,"
  echo "        escreve 'no python3 found' em logs/topology.log e sai sem erro"
  echo "        para nao derrubar a coleta. Resultado: a pagina aparece, o grafo"
  echo "        fica em {\"nodes\":[],\"links\":[]}."
  echo
  echo "        Oracle Linux / RHEL 7:   yum install -y python3"
  echo "        se o repositorio nao tiver:  yum install -y rh-python36"
fi


# O verificador roda no seu shell; o gancho roda pelo cron, com PATH minimo e
# sem os perfis carregados. Nao basta existir python3: o gancho tem de achar.
if [ -n "$ACHOU" ]; then
  echo
  echo "-- o gancho INSTALADO acha este python3? --"
  G="$INPUTDIR/topology/bin/user_script_topology.sh"
  if [ -f "$G" ]; then
    if grep -q "TOPO_PY" "$G"; then
      ok "o gancho aceita TOPO_PY (versao nova)"
    else
      aviso "gancho antigo: nao aceita TOPO_PY nem procura o caminho do SCL"
    fi
    # a lista literal de candidatos do gancho instalado
    CAND=$(sed -n 's/^for c in \(.*\); do$/\1/p;s/^for c in \(.*\) \\$/\1/p' "$G" | head -1)
    echo "         candidatos do gancho: ${CAND:-?}"
    ENCONTRA=nao
    for c in $CAND; do
      case $c in '"'"'${TOPO_PY:-}'"'"'|'"'"'$'"'"'*) continue ;; esac
      command -v "$c" >/dev/null 2>&1 || continue
      "$c" -c '"'"'import sys;sys.exit(0 if sys.version_info[0]>=3 else 1)'"'"' 2>/dev/null \
        && { ENCONTRA=$(command -v "$c"); break; }
    done
    if [ "$ENCONTRA" = nao ]; then
      falta "o gancho NAO acha python3 com estes candidatos"
      echo "          python3 esta em: $ACHOU"
      echo "          Resolva com TOPO_PY em etc/.magic, que o load.sh carrega:"
      printf "            printf '%%s\\\\n' 'TOPO_PY=%s' 'export TOPO_PY' >> %s\n" \
             "$ACHOU" "$INPUTDIR/etc/.magic"
      grep -q "TOPO_PY" "$G" || \
        echo "          ATENCAO: este gancho nao le TOPO_PY - atualize o pacote primeiro"
    else
      ok "o gancho acharia $ENCONTRA"
      echo "         entao o log abaixo e de ANTES desta instalacao;"
      echo "         rode ./load.sh e confira de novo"
    fi
  fi
fi

echo
echo "-- o gancho roda na coleta? --"
if [ -f "$INPUTDIR/load.sh" ] && grep -q "user_script" "$INPUTDIR/load.sh"; then
  ok "load.sh roda bin/user_script*.sh"
else
  falta "load.sh nao roda os user_script*.sh"
fi
for f in "$INPUTDIR/bin/user_script_topology.sh" "$INPUTDIR/topology/bin/user_script_topology.sh"; do
  [ -f "$f" ] || continue
  [ -x "$f" ] && ok "$(echo "$f" | sed "s|$INPUTDIR/||") executavel" \
              || { falta "$(echo "$f" | sed "s|$INPUTDIR/||") NAO executavel"
                   [ "$CORRIGIR" = 1 ] && chmod +x "$f" && echo "          -> corrigido"; }
done

echo
echo "-- coleta automatica --"
CA="$INPUTDIR/topology/bin/coleta-automatica.sh"
if [ ! -f "$CA" ]; then
  aviso "coleta-automatica.sh nao instalado (pacote anterior a 2026-10-15)"
else
  # Onde procurar o agendamento. CRON_ARQS existe para teste.
  CRON_ARQS="${CRON_ARQS:-/etc/cron.d/* /var/spool/cron/* /var/spool/cron/crontabs/*}"
  # A cadencia vem da propria linha do cron. O limite de "parou?" era fixo em
  # 36h, certo para uma coleta diaria e errado para qualquer outra: uma semanal
  # seria acusada de parada de segunda a sabado, toda semana. COLETA_INTERVALO_DIAS
  # sobrepoe a deducao. Os cinco primeiros campos sao os mesmos no /etc/cron.d
  # (que tem usuario depois) e no crontab de usuario.
  # shellcheck disable=SC2086
  LINHA_CRON=$(grep -hs "coleta-automatica" $CRON_ARQS 2>/dev/null | grep -v '^[[:space:]]*#' | head -1)
  INTERVALO="${COLETA_INTERVALO_DIAS:-}"
  if [ -z "$INTERVALO" ]; then
    INTERVALO=1
    if [ -n "$LINHA_CRON" ]; then
      c_dom=$(echo "$LINHA_CRON" | awk '{print $3}')
      c_dow=$(echo "$LINHA_CRON" | awk '{print $5}')
      if [ "$c_dom" != "*" ]; then INTERVALO=31       # dia do mes fixo: mensal
      elif [ "$c_dow" != "*" ]; then INTERVALO=7      # dia da semana fixo: semanal (pior caso)
      fi
    fi
  fi
  LIMITE_H=$(( INTERVALO * 24 + 12 ))                 # uma execucao atrasada de meio dia ainda e normal
  ST="$INPUTDIR/topology/facts/coleta-auto.status"
  if [ -r "$ST" ]; then
    r=$(sed -n 's/^resultado=//p' "$ST"); q=$(sed -n 's/^quando=//p' "$ST")
    h=$(sed -n 's/^hosts_ok=//p' "$ST");  e=$(sed -n 's/^hosts_esperados=//p' "$ST")
    m=$(sed -n 's/^mapa=//p' "$ST");      d=$(sed -n 's/^detalhe=//p' "$ST")
    case "$r" in
      ok)      ok "ultima execucao $q: $h de $e hosts, mapa $m" ;;
      atencao) falta "ultima execucao $q importou, mas o mapa ficou '$m': $d" ;;
      *)       falta "ultima execucao $q FALHOU: $d" ;;
    esac
    # a idade conta: uma coleta agendada que parou nao da erro nenhum
    idade=$(( $(date +%s) - $(date -d "$q" +%s 2>/dev/null || echo 0) ))
    if [ "$idade" -gt $(( LIMITE_H * 3600 )) ] && [ "$idade" -lt 4000000000 ]; then
      falta "a ultima execucao foi ha $(( idade / 3600 ))h (cadencia de $INTERVALO dia(s), limite ${LIMITE_H}h) - o agendamento parou?"
    fi
  else
    aviso "a coleta automatica nunca rodou (sem $ST)"
  fi
  # agendamento: cron.d, crontab do usuario ou de root
  if [ -n "$LINHA_CRON" ]; then
    ok "agendamento encontrado no cron (cadencia deduzida: $INTERVALO dia(s))"
  else
    aviso "nenhum agendamento no cron. Para ver a linha: sh $CA -c"
  fi
  if [ -L "$INPUTDIR/topology/facts/coleta-auto" ]; then
    ok "importacao em uso: $(readlink "$INPUTDIR/topology/facts/coleta-auto")"
  fi
fi

echo
echo "-- menu --"
M="$INPUTDIR/tmp/menu.txt"
if [ -f "$M" ]; then
  if grep -q "topologia.html" "$M"; then
    ok "tmp/menu.txt tem a entrada Topologia"
  else
    falta "tmp/menu.txt sem a entrada - o menu e de antes do update"
    if [ "$CORRIGIR" = 1 ]; then
      rm -f "$M" "$M-tmp" && echo "          -> apagado; o proximo load.sh o regenera"
    else
      echo "          rm -f $M   e rode ./load.sh"
    fi
  fi
else
  aviso "tmp/menu.txt ausente - sera gerado no proximo load.sh"
fi
# O painel de ferramentas da direita (Utilities) e estatico no index.html, nao
# vem do menu.txt: registrar so no menu.txt deixa a pagina sem porta de entrada.
for d in "$INPUTDIR/html" "$INPUTDIR/www" "${WEBDIR:-}"; do
  [ -n "$d" ] && [ -f "$d/index.html" ] || continue
  if grep -q 'xoruxfork topology' "$d/index.html"; then
    ok "$(basename "$d")/index.html tem Topologia em Utilities"
  else
    falta "$(basename "$d")/index.html SEM a entrada em Utilities"
    echo "          E por aqui que se chega ao grafo. Reinstale o pacote e"
    echo "          rode ./load.sh, que recopia o index.html para o WEBDIR."
  fi
done

I="$INPUTDIR/bin/install-html.sh"
[ -f "$I" ] && { grep -q "xoruxfork topology" "$I" && ok "install-html.sh registra a pagina" \
                                                   || falta "install-html.sh sem o registro da pagina"; }

echo
echo "-- o servidor web alcanca? --"
for d in "$INPUTDIR/www" "$INPUTDIR/html"; do
  [ -d "$d" ] || continue
  [ -f "$d/topologia.html" ] && ok "$(basename "$d")/topologia.html publicado" \
                             || aviso "$(basename "$d")/topologia.html ausente"
done
if [ -d "$INPUTDIR/topology" ]; then
  modo=$(ls -ld "$INPUTDIR/topology" | cut -c1-10)
  case $modo in
    *r*x*r*x*) ok "topology/ legivel pelo grupo ($modo)" ;;
    *) falta "topology/ sem leitura de grupo ($modo) - o CGI roda como apache"
       [ "$CORRIGIR" = 1 ] && chmod -R g+rX "$INPUTDIR/topology" && echo "          -> corrigido" ;;
  esac
  for sub in uploads facts; do
    [ -d "$INPUTDIR/topology/$sub" ] || {
      aviso "topology/$sub ausente (a importacao de planilhas precisa dele)"
      [ "$CORRIGIR" = 1 ] && mkdir -p "$INPUTDIR/topology/$sub" && chmod 775 "$INPUTDIR/topology/$sub" \
        && echo "          -> criado"
      continue; }
    w=$(ls -ld "$INPUTDIR/topology/$sub" | cut -c6)
    [ "$w" = "w" ] && ok "topology/$sub gravavel pelo grupo" \
                   || { falta "topology/$sub nao gravavel pelo grupo"
                        [ "$CORRIGIR" = 1 ] && chmod g+w "$INPUTDIR/topology/$sub" && echo "          -> corrigido"; }
  done
fi

echo
echo "-- fontes de dados do grafo --"
# CONFIG.json alimenta o Power; data.db alimenta VMware, Nutanix, OracleDB e
# todo o STOR2RRD. Sem o segundo o grafo fica so com os LPAR.
NCFG=$(find "$INPUTDIR/data" -maxdepth 3 -name CONFIG.json 2>/dev/null | wc -l)
[ "$NCFG" -gt 0 ] && ok "$NCFG CONFIG.json (Power/VIOS)" \
                  || aviso "nenhum CONFIG.json - sem LPAR no grafo"

ACHOU_DB=0
for c in "$INPUTDIR/data/data.db" \
         "$(dirname "$INPUTDIR")/lpar2rrd/data/data.db" \
         "$(dirname "$INPUTDIR")/stor2rrd/data/data.db" \
         /home/lpar2rrd/lpar2rrd/data/data.db \
         /home/stor2rrd/stor2rrd/data/data.db; do
  [ -f "$c" ] || continue
  case " $VISTOS " in *" $c "*) continue ;; esac
  VISTOS="${VISTOS:-} $c"
  ACHOU_DB=$((ACHOU_DB+1))
  n=""
  command -v sqlite3 >/dev/null 2>&1 && \
    n=$(sqlite3 "file:$c?mode=ro" "SELECT count(*) FROM object_items" 2>/dev/null ||
        sqlite3 "file:$c?mode=ro" "SELECT count(*) FROM objects" 2>/dev/null)
  ok "$c${n:+  ($n itens)}"
done
if [ "$ACHOU_DB" -eq 0 ]; then
  aviso "nenhum data.db (so existe com a integracao Xormon ativa)"
  echo "         Nao e impeditivo: as plataformas sao lidas de data/ abaixo."
  echo "         Se existir noutro caminho:  TOPO_DB=/caminho/data.db em etc/.magic"
fi

# o inventario que cada coletor grava em data/<Plataforma>/ - a fonte de oVirt,
# Nutanix, Proxmox, Kubernetes, OpenShift, FusionCompute, Cloudstack, OracleVM
NPLAT=0
for rel in oVirt/metadata.json NUTANIX/conf.json Proxmox/conf.json \
           Kubernetes/conf.json Openshift/conf.json FusionCompute/conf.json \
           Cloudstack/conf.json OracleVM/conf.json Docker/conf.json \
           AWS/conf.json Azure/conf.json GCloud/conf.json; do
  f="$INPUTDIR/data/$rel"
  [ -f "$f" ] || continue
  NPLAT=$((NPLAT+1))
  n=$(tr -d ' \n' < "$f" | grep -o '"labels"' >/dev/null 2>&1 && echo sim || echo nao)
  ok "data/$rel ($(wc -c < "$f") bytes, labels=$n)"
done
[ "$NPLAT" -eq 0 ] && aviso "nenhum inventario de plataforma em data/ - so Power no grafo"
INV="$INPUTDIR/topology/facts/inventory.csv"
[ -f "$INV" ] && ok "facts/inventory.csv: $(( $(wc -l < "$INV") - 1 )) linha(s)" \
              || aviso "facts/inventory.csv ausente"

echo
echo "-- ultima execucao --"
L="$INPUTDIR/logs/topology.log"
if [ -f "$L" ]; then
  echo "  $L:"
  tail -6 "$L" | sed 's/^/    /'
else
  aviso "logs/topology.log ausente - o gancho nunca rodou"
fi

echo
echo "=========================================================="
if [ "$FALTA" -eq 0 ]; then
  echo " nada faltando"
else
  echo " $FALTA item(ns) faltando"
  [ "$CORRIGIR" = 0 ] && echo " Para o que e automatico:  sh $0 --corrigir"
fi
echo "=========================================================="
