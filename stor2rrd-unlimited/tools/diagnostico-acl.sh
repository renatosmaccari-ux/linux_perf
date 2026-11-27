#!/bin/sh
#
# diagnostico-acl.sh - confere a infraestrutura de "gestao de usuarios com ACL"
# do LPAR2RRD (https://lpar2rrd.com/apache_auth.php) numa instalacao fora da
# Virtual Appliance.
#
# O procedimento do manual para esse caso tem quatro pontos, e e isto que se confere:
#   1. Apache: "AllowOverride AuthConfig FileInfo" nos <Directory> de www/ e do cgi
#   2. Apache reiniciado depois disso
#   3. html/.htaccess copiado para www/ e para o diretorio cgi, com o caminho
#      certo de etc/web_config/htusers.cfg
#   4. gestao de usuarios disponivel no produto (menu -> User management)
# O bin/acl_enable.sh e do procedimento da Virtual Appliance e NAO e esperado aqui.
#
# SOMENTE LEITURA. Nao imprime o conteudo de htusers.cfg nem de outro arquivo de
# senhas: so existencia, dono, modo, tamanho e quantidade de linhas.
#
# Uso, como root:
#   sh diagnostico-acl.sh 2>&1 | tee /root/acl-diag.txt
#   INPUTDIR=/home/lpar2rrd/lpar2rrd sh diagnostico-acl.sh
#   APACHE_CONF="/etc/httpd/conf.d /etc/httpd/conf" sh diagnostico-acl.sh

set -u
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${PATH:-}"

OK=0; FALTA=0; AVISO=0
ok()    { printf '  [ ok ]  %s\n' "$1"; OK=$((OK + 1)); }
falta() { printf '  [FALTA] %s\n' "$1"; FALTA=$((FALTA + 1)); }
aviso() { printf '  [ !! ]  %s\n' "$1"; AVISO=$((AVISO + 1)); }
tit()   { printf '\n== %s ==\n' "$1"; }
meta()  { ls -ldZ "$1" 2>/dev/null | awk '{printf "%s %s:%s", $1, $3, $4; if ($5 ~ /:/) printf " %s", $5}' ; }

INPUTDIR="${INPUTDIR:-}"
if [ -z "$INPUTDIR" ]; then
  for d in /home/lpar2rrd/lpar2rrd /home/stor2rrd/stor2rrd /opt/lpar2rrd /opt/stor2rrd; do
    [ -d "$d/bin" ] && INPUTDIR=$d && break
  done
fi
[ -n "$INPUTDIR" ] && [ -d "$INPUTDIR/bin" ] || { echo "nao achei a instalacao. Use: INPUTDIR=/caminho sh $0"; exit 1; }
CGIDIR=""; for d in "$INPUTDIR"/lpar2rrd-cgi "$INPUTDIR"/stor2rrd-cgi; do [ -d "$d" ] && CGIDIR=$d && break; done
WEBU=$(ps -eo user,comm 2>/dev/null | awk '$2 ~ /^(httpd|apache2)$/ && $1!="root" {print $1; exit}')

# o usuario do Apache le este arquivo? So da para testar como root.
web_le() {
  [ -n "$WEBU" ] && [ "$(id -u)" = 0 ] || return 2
  su -s /bin/sh "$WEBU" -c "test -r '$1'" 2>/dev/null
}

echo "diagnostico-acl: $(date '+%Y-%m-%d %H:%M:%S') em $(hostname) como $(id -un)"
echo "produto: $INPUTDIR   cgi: ${CGIDIR:-<nao encontrado>}   apache roda como: ${WEBU:-<nao esta rodando>}"

# ---------------------------------------------------------------- produto
tit "produto e edicao"
if [ -f "$INPUTDIR/bin/HostCfg.pm" ]; then echo "  produto: LPAR2RRD"; else echo "  produto: STOR2RRD (o manual consultado e do LPAR2RRD)"; fi
ed=$(perl -I"$INPUTDIR/bin" -MXoruxEdition -e 'print premium()' 2>/dev/null)
[ -z "$ed" ] && ed=$(cd "$INPUTDIR/bin" 2>/dev/null && perl -e 'for my $f ("./premium.pl","./standard.pl") { if (-f $f) { require $f; last } } print premium()' 2>/dev/null)
echo "  premium(): \"${ed:-?}\" (${#ed} caracteres; 6 = sem limites, 4 = gratuita)"

# --------------------------------------------------- acl_enable.sh (appliance)
tit "acl_enable.sh"
if [ -e "$INPUTDIR/bin/acl_enable.sh" ]; then
  ok "bin/acl_enable.sh existe ($(meta "$INPUTDIR/bin/acl_enable.sh"))"
else
  aviso "bin/acl_enable.sh nao existe. E ESPERADO: o manual o reserva a Virtual Appliance; fora dela vale o procedimento manual abaixo"
fi

# ------------------------------------------------- 3. .htaccess e htusers.cfg
tit ".htaccess e arquivo de usuarios"
HT="$INPUTDIR/html/.htaccess"
if [ -f "$HT" ]; then ok "modelo html/.htaccess existe ($(meta "$HT"))"
else falta "html/.htaccess nao existe: e dele que se copia para www/ e para o cgi"; fi

for d in "$INPUTDIR/www" ${CGIDIR:+"$CGIDIR"}; do
  rot="${d#$INPUTDIR/}"
  if [ ! -d "$d" ]; then falta "diretorio $rot nao existe"; continue; fi
  if [ -f "$d/.htaccess" ]; then
    if [ -f "$HT" ] && cmp -s "$HT" "$d/.htaccess"; then ok "$rot/.htaccess existe e e igual ao modelo ($(meta "$d/.htaccess"))"
    else aviso "$rot/.htaccess existe mas DIFERE do modelo html/.htaccess ($(meta "$d/.htaccess"))"; fi
    web_le "$d/.htaccess"; r=$?
    [ "$r" = 1 ] && falta "'$WEBU' nao le $rot/.htaccess (o manual manda copiar com umask 022)"
  else
    falta "$rot/.htaccess nao existe (passo 3 do manual: cp -p html/.htaccess $rot)"
  fi
done

echo "  -- diretivas de autenticacao de html/.htaccess (so as diretivas):"
if [ -f "$HT" ]; then
  grep -nE '^[[:space:]]*(Auth|Require|Satisfy|Order|Allow|Deny|ErrorDocument|SetEnv|RewriteEngine|RewriteRule|Header)' "$HT" | sed 's/^/     /'
  UF=$(grep -hE '^[[:space:]]*AuthUserFile' "$HT" | awk '{print $2}' | tr -d '"' | head -1)
  esperado="$INPUTDIR/etc/web_config/htusers.cfg"
  if [ -z "$UF" ]; then
    falta "html/.htaccess nao tem AuthUserFile"
  elif [ "$UF" != "$esperado" ]; then
    falta "AuthUserFile aponta para $UF, mas o arquivo de usuarios do produto fica em $esperado (o manual: 'make sure there is right directory path')"
  else
    ok "AuthUserFile aponta para $esperado"
  fi
fi

HU="$INPUTDIR/etc/web_config/htusers.cfg"
if [ -f "$HU" ]; then
  ok "htusers.cfg existe ($(meta "$HU"); $(grep -c . "$HU" 2>/dev/null) usuario(s))"
  web_le "$HU"; r=$?
  [ "$r" = 1 ] && falta "'$WEBU' nao le htusers.cfg: o Apache nao consegue autenticar ninguem"
  [ "$r" = 0 ] && ok "'$WEBU' le htusers.cfg"
else
  aviso "etc/web_config/htusers.cfg nao existe. O manual indica o login inicial admin/admin, o que pressupoe que o arquivo exista; o texto consultado nao diz se ele vem com o produto ou e criado na ativacao"
fi

# ---------------------------------------------- 4. gestao de usuarios no produto
tit "gestao de usuarios no produto (a tela 'User management')"
n1=$(grep -rIl 'htusers' "$INPUTDIR/bin" "$INPUTDIR/html" "$INPUTDIR"/*-cgi 2>/dev/null | grep -v '\.htaccess$' | wc -l | tr -d ' ')
n2=$(grep -rIil 'user management' "$INPUTDIR/bin" "$INPUTDIR/html" 2>/dev/null | wc -l | tr -d ' ')
n3=$(grep -rIl 'REMOTE_USER' "$INPUTDIR/bin" "$INPUTDIR"/*-cgi 2>/dev/null | wc -l | tr -d ' ')
echo "  arquivos de codigo que citam htusers.cfg (fora do .htaccess): $n1"
echo "  arquivos que citam 'User management': $n2"
echo "  arquivos que leem REMOTE_USER (o usuario que o Apache autenticou): $n3"
grep -rIl 'htusers' "$INPUTDIR/bin" "$INPUTDIR/html" "$INPUTDIR"/*-cgi 2>/dev/null | grep -v '\.htaccess$' | head -12 | sed "s|$INPUTDIR/|     |"
if [ "$n1" -gt 0 ] && [ "$n2" -gt 0 ]; then ok "o codigo da gestao de usuarios esta presente nesta instalacao"
else falta "nao achei codigo de gestao de usuarios (nenhuma referencia a htusers fora do .htaccess, ou a 'User management'). Indica que o recurso nao foi distribuido nesta versao ou edicao: o Apache configurado nao o cria"; fi
[ "$n3" -gt 0 ] || aviso "nenhum codigo le REMOTE_USER: o produto nao saberia quem esta logado"

# -------------------------------------------------------------- 1 e 2. Apache
tit "Apache"
HTTPD=""; for c in httpd apache2 apachectl apache2ctl; do command -v "$c" >/dev/null 2>&1 && HTTPD=$c && break; done
[ -n "$HTTPD" ] && ok "servidor web: $(command -v "$HTTPD")" || falta "nenhum httpd/apache2 no PATH"
if [ -n "$HTTPD" ]; then
  mods=$("$HTTPD" -M 2>/dev/null | awk '{print $1}')
  for m in auth_basic_module authn_file_module authz_user_module authz_core_module; do
    printf '%s\n' "$mods" | grep -qx "$m" && ok "modulo $m carregado" || falta "modulo $m nao aparece em '$HTTPD -M' (a autenticacao basica precisa dele)"
  done
fi
command -v getenforce >/dev/null 2>&1 && echo "     SELinux: $(getenforce 2>/dev/null)"

APACHE_CONF="${APACHE_CONF:-/etc/httpd/conf.d /etc/httpd/conf /etc/apache2/conf-enabled /etc/apache2/sites-enabled /etc/apache2/conf.d}"
CONFS=""
for d in $APACHE_CONF; do
  [ -d "$d" ] || continue
  for f in "$d"/*.conf; do
    [ -f "$f" ] && grep -qiE 'lpar2rrd|stor2rrd' "$f" 2>/dev/null && CONFS="$CONFS $f"
  done
done
if [ -z "$CONFS" ]; then
  falta "nenhum .conf do Apache menciona lpar2rrd/stor2rrd (procurado em: $APACHE_CONF)"
else
  for f in $CONFS; do echo "  -- $f ($(meta "$f"))"; done
  # AllowOverride de cada <Directory> do produto: sem AuthConfig e FileInfo o
  # Apache IGNORA o .htaccess e nunca pede usuario e senha
  for alvo in "$INPUTDIR/www" ${CGIDIR:+"$CGIDIR"}; do
    rot="${alvo#$INPUTDIR/}"
    # shellcheck disable=SC2086
    val=$(awk -v alvo="$alvo" '
      tolower($1) ~ /^<directory/ { d=$2; gsub(/[">]/, "", d); sub(/\/$/, "", d); dentro=(d==alvo); next }
      tolower($1) ~ /^<\/directory/ { dentro=0; next }
      dentro && tolower($1)=="allowoverride" { $1=""; print; exit }' $CONFS 2>/dev/null)
    if [ -z "$val" ]; then
      falta "nao achei um <Directory \"$alvo\"> com AllowOverride no Apache (passo 1 do manual)"
    else
      v=$(printf '%s' "$val" | tr 'A-Z' 'a-z')
      case "$v" in
        *all*) ok "$rot: AllowOverride$val" ;;
        *authconfig*fileinfo*|*fileinfo*authconfig*) ok "$rot: AllowOverride$val" ;;
        *) falta "$rot: AllowOverride$val - o manual exige 'AuthConfig FileInfo'; sem isso o .htaccess e ignorado e nao ha login" ;;
      esac
    fi
  done
  grep -hqiE '^[[:space:]]*Alias[[:space:]]+/(lpar|stor)2rrd[[:space:]]' $CONFS && ok "Alias /lpar2rrd presente" || aviso "nenhum 'Alias /lpar2rrd' nos .conf encontrados"
  grep -hqiE '^[[:space:]]*ScriptAlias[[:space:]]+/(lpar|stor)2rrd-cgi' $CONFS && ok "ScriptAlias /lpar2rrd-cgi/ presente" || aviso "nenhum 'ScriptAlias /lpar2rrd-cgi/' nos .conf encontrados"
  echo "  -- Apache reiniciado depois da ultima alteracao dos .conf?"
  pid=$(cat /var/run/httpd/httpd.pid /var/run/httpd.pid /var/run/apache2/apache2.pid 2>/dev/null | head -1)
  if [ -n "$pid" ] && [ -d "/proc/$pid" ]; then
    ini=$(stat -c %Y "/proc/$pid" 2>/dev/null)
    for f in $CONFS; do
      m=$(stat -c %Y "$f" 2>/dev/null)
      [ -n "$ini" ] && [ -n "$m" ] && [ "$m" -gt "$ini" ] && falta "$f foi alterado DEPOIS de o Apache iniciar: reinicie (apachectl restart)"
    done
    ok "conferido contra o inicio do processo (pid $pid)"
  else
    aviso "nao consegui ler o pid do Apache para comparar com a data dos .conf"
  fi
fi

# ------------------------------------------------------------------ resumo
tit "resumo"
echo "  ok: $OK   falta: $FALTA   avisos: $AVISO"
echo "  Envie este texto inteiro. O conteudo de htusers.cfg e de senhas nao foi lido."
