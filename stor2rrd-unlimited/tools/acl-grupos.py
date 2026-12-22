#!/usr/bin/env python3
"""Cria grupos de ACL em etc/web_config/users.json (LPAR2RRD/STOR2RRD).

Cada grupo recebe um ACL por Custom Group (ACL.cgroups), no mesmo formato do
grupo 'admins'. Nao altera usuarios, senhas, 'admins' nem 'ReadOnly'.

  acl-grupos.py --grupo Power-AIX=IBM-LPAR,IBM-Pool --grupo Virtualizacao=RHV
  acl-grupos.py --grupo Power-AIX=IBM-LPAR,IBM-Pool --aplicar

Sem --aplicar apenas mostra o que faria (nada e gravado).
"""
import argparse, copy, csv, hashlib, json, os, re, shutil, sys, tempfile, time

RESERVADOS = ("admins", "ReadOnly")
# chaves de ACL.sections gravadas pela interface do produto (users.json)
TODAS_SECOES = ("cgroup", "power", "cmc", "vmware", "nutanix", "proxmox", "fusioncompute", "ovirt",
                "xen", "hyperv", "solaris", "oraclevm", "linux", "aws", "azure", "gcloud",
                "cloudstack", "kubernetes", "openshift", "docker", "oracledb", "postgres",
                "sqlserver", "db2", "solo")
SECOES = tuple(x for x in TODAS_SECOES if x != "cgroup")  # "cgroup" nunca: liberaria todos os custom groups


def sha(p):
    with open(p, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def carrega(p):
    with open(p, encoding="utf-8") as f:
        return json.load(f)


def customs_existentes(cfgdir):
    nomes = set()
    p = os.path.join(cfgdir, "custom_groups.cfg")
    if not os.path.isfile(p):
        return None
    with open(p, encoding="utf-8", errors="replace") as f:
        for ln in f:
            ln = ln.strip()
            if not ln or ln.startswith("#"):
                continue
            c = re.split(r"(?<!\\):", ln)  # o produto grava ':' dentro do regex como '\:'
            if len(c) >= 4:
                nomes.add(c[3])
    return nomes


def parse_grupos(itens):
    out = {}
    for it in itens:
        if "=" not in it:
            sys.exit("erro: --grupo '%s' deve ser Nome=cgrupo1,cgrupo2" % it)
        nome, lst = it.split("=", 1)
        nome = nome.strip()
        cg = [x.strip() for x in lst.split(",") if x.strip()]
        if not nome or not cg:
            sys.exit("erro: --grupo '%s' sem nome ou sem custom group" % it)
        if nome in RESERVADOS:
            sys.exit("erro: '%s' e grupo original e nao e alterado por este script" % nome)
        if "*" in nome or "*" in "".join(cg):
            sys.exit("erro: '*' nao e aceito (liberaria tudo)")
        out[nome] = cg
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--base", default=os.environ.get("INPUTDIR", "/home/lpar2rrd/lpar2rrd"))
    ap.add_argument("--grupo", action="append", default=[], metavar="Nome=cg1,cg2")
    ap.add_argument("--desc", action="append", default=[], metavar="Nome=texto")
    ap.add_argument("--secao", action="append", default=[], metavar="Nome=power,linux",
                    help="secoes inteiras liberadas ao grupo: %s" % ", ".join(SECOES))
    ap.add_argument("--vms-arquivo", action="append", default=[], metavar="Nome=arquivo.csv",
                    help="VMs VMware liberadas ao grupo; CSV 'cluster,vm' (substitui ACL.vms do grupo)")
    ap.add_argument("--remover", action="append", default=[], metavar="Nome",
                    help="remove grupo sem membros (recusa se houver usuarios nele)")
    ap.add_argument("--atualizar", action="store_true",
                    help="troca o ACL de grupo ja existente (vale para TODOS os --grupo desta execucao)")
    ap.add_argument("--ignorar-dono", action="store_true",
                    help="grava mesmo se nao der para manter o dono do users.json (nao recomendado)")
    ap.add_argument("--forcar-cgroup", action="store_true", help="aceita custom group inexistente")
    ap.add_argument("--aplicar", action="store_true")
    a = ap.parse_args()
    if not a.grupo and not a.remover:
        ap.error("informe ao menos um --grupo ou --remover")

    cfgdir = os.path.join(a.base, "etc", "web_config")
    arq = os.path.join(cfgdir, "users.json")
    if not os.path.isfile(arq):
        sys.exit("erro: %s nao existe" % arq)
    novos = parse_grupos(a.grupo)
    for r in a.remover:
        if r in RESERVADOS or r in novos:
            sys.exit("erro: nao e possivel remover '%s'" % r)
    secoes = {}
    for it in a.secao:
        if "=" not in it:
            sys.exit("erro: --secao '%s' deve ser Nome=power,linux" % it)
        n, lst = it.split("=", 1)
        sc = [x.strip() for x in lst.split(",") if x.strip()]
        if n not in novos:
            sys.exit("erro: --secao '%s' sem --grupo correspondente" % n)
        ruim = [x for x in sc if x not in SECOES]
        if ruim or not sc:
            sys.exit("erro: secao invalida %s (validas: %s; 'cgroup' e recusada)" % (ruim or sc, ", ".join(SECOES)))
        secoes[n] = {k: (k in sc) for k in TODAS_SECOES}
    vmsg = {}
    for it in a.vms_arquivo:
        if "=" not in it:
            sys.exit("erro: --vms-arquivo '%s' deve ser Nome=arquivo.csv" % it)
        n, caminho = it.split("=", 1)
        if n not in novos:
            sys.exit("erro: --vms-arquivo '%s' sem --grupo correspondente" % n)
        d = {}
        with open(caminho, encoding="utf-8-sig", newline="") as f:
            for lin in csv.reader(f):
                if not lin or not lin[0].strip() or lin[0].lstrip().startswith("#"):
                    continue
                if len(lin) < 2 or not lin[0].strip() or not lin[1].strip():
                    sys.exit("erro: linha invalida em %s: %r (esperado cluster,vm)" % (caminho, lin))
                cl, vm = lin[0].strip(), lin[1].strip()
                if cl == "*" or vm == "*":
                    sys.exit("erro: '*' nao e aceito em %s" % caminho)
                d.setdefault(cl, set()).add(vm)
        if not d:
            sys.exit("erro: %s sem nenhuma VM" % caminho)
        vmsg[n] = {k: sorted(v) for k, v in sorted(d.items())}
    descs = dict(d.split("=", 1) for d in a.desc if "=" in d)

    existentes = customs_existentes(cfgdir)
    if existentes is None:
        print("aviso: custom_groups.cfg nao encontrado; nomes nao validados")
    else:
        ruins = sorted({c for cg in novos.values() for c in cg} - existentes)
        if ruins and not a.forcar_cgroup:
            sys.exit("erro: custom group inexistente: %s\n  existentes (%d): %s"
                     % (", ".join(ruins), len(existentes),
                        ", ".join(sorted(x for x in existentes if len(x) <= 40)[:40])))

    antes_hash = sha(arq)
    orig = carrega(arq)
    if not isinstance(orig.get("groups"), dict):
        sys.exit("erro: users.json sem o bloco 'groups'; nada alterado")
    novo = copy.deepcopy(orig)
    mudou = []
    def resumo(cg, sec, vmsd):
        ligadas = sorted(k for k, v in (sec or {}).items() if v)
        nvms = sum(len(x) for x in vmsd.values()) if vmsd is not None else "-"
        return "cgroups=%s secoes=%s vms=%s" % (cg, ligadas, nvms)

    for nome, cg in novos.items():
        g = novo["groups"].get(nome)
        acl = {"lpars": {}, "vms": {}, "pools": {}, "cgroups": cg, "solo": {}}
        sec = secoes.get(nome)
        if sec:
            acl["sections"] = sec
        vmsd = vmsg.get(nome)
        if vmsd is not None:
            acl["vms"] = vmsd
        if g is None:
            novo["groups"][nome] = {"ACL": acl, "description": descs.get(nome, "Grupo " + nome)}
            mudou.append("criar   %-20s %s" % (nome, resumo(cg, sec, vmsd)))
            continue
        atual = g.get("ACL", {})
        mesmo_acl = (atual.get("cgroups") == cg
                     and (sec is None or atual.get("sections") == sec)
                     and (vmsd is None or atual.get("vms") == vmsd))
        mesma_desc = nome not in descs or g.get("description") == descs[nome]
        if mesmo_acl and mesma_desc:
            print("igual   %-20s (ja existe com o mesmo ACL)" % nome)
        elif not a.atualizar:
            print("existe  %-20s com %s diferente; use --atualizar para trocar"
                  % (nome, "ACL" if not mesmo_acl else "descricao"))
        else:
            g["ACL"] = acl if "ACL" not in g else dict(g["ACL"], cgroups=cg)
            if sec:
                g["ACL"]["sections"] = sec
            if vmsd is not None:
                g["ACL"]["vms"] = vmsd
            if nome in descs:
                g["description"] = descs[nome]
            mudou.append("atualiz %-20s %s" % (nome, resumo(cg, sec, vmsd)))
    for r in a.remover:
        if r not in novo["groups"]:
            print("ausente %-20s (nada a remover)" % r)
            continue
        membros = sorted(u for u, v in (novo.get("users") or {}).items()
                         if isinstance(v, dict) and r in (v.get("groups") or []))
        if membros:
            sys.exit("erro: grupo '%s' tem usuarios (%s); mova-os antes de remover" % (r, ", ".join(membros)))
        del novo["groups"][r]
        mudou.append("remover %-20s (sem membros)" % r)
    for m in mudou:
        print(m)
    if not mudou:
        print("nada a fazer.")
        return 0
    if not a.aplicar:
        print("\n(simulacao) nada foi gravado. Rode de novo com --aplicar.")
        return 0

    # nada mudou fora dos grupos alvo?
    for k in orig:
        if k != "groups" and orig[k] != novo[k]:
            sys.exit("erro interno: bloco '%s' mudou; abortado" % k)
    for g in orig["groups"]:
        if g not in novos and g not in a.remover and orig["groups"][g] != novo["groups"][g]:
            sys.exit("erro interno: grupo '%s' mudou; abortado" % g)

    st = os.stat(arq)
    bak = "%s.bak-%s-%d" % (arq, time.strftime("%Y%m%d_%H%M%S"), os.getpid())
    try:
        shutil.copy2(arq, bak)
    except OSError as e:
        sys.exit("erro: nao consegui criar o backup (%s); nada foi alterado" % e)
    fd, tmp = tempfile.mkstemp(prefix=".users.json.", dir=cfgdir)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(novo, f, indent=2, ensure_ascii=False)
            f.write("\n")
        if carrega(tmp) != novo:
            raise RuntimeError("releitura do temporario difere do esperado")
        os.chmod(tmp, st.st_mode & 0o7777)
        try:
            os.chown(tmp, st.st_uid, st.st_gid)
        except PermissionError:
            pass
        nst = os.stat(tmp)
        if (nst.st_uid, nst.st_gid) != (st.st_uid, st.st_gid) and not a.ignorar_dono:
            raise RuntimeError(
                "nao consigo manter o dono do users.json (%d:%d); o servidor web perderia a escrita. "
                "Rode como root ou como o dono do arquivo (ou use --ignorar-dono)" % (st.st_uid, st.st_gid))
        if sha(arq) != antes_hash:
            raise RuntimeError("users.json mudou durante a execucao (outra gravacao); nada foi trocado")
        os.replace(tmp, arq)
    except Exception as e:
        if os.path.exists(tmp):
            os.unlink(tmp)
        sys.exit("erro: %s\n  users.json original intacto; backup em %s" % (e, bak))

    try:
        fim = carrega(arq)
        assert fim == novo
    except Exception:
        shutil.copy2(bak, arq)
        sys.exit("erro: verificacao final falhou; users.json restaurado de %s" % bak)
    print("\ngravado: %s\nbackup:  %s\ndono/permissao preservados." % (arq, bak))
    print("Restaurar: cp -p %s %s" % (bak, arq))
    return 0


if __name__ == "__main__":
    sys.exit(main())
