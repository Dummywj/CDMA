"""Replay the original screens using only the remote MATLAB host."""
from checks import *
from paired import resolve,confirm
from build import generate,FAST,RACE


def environment():
    STAGE.mkdir(parents=True,exist_ok=True)
    m.write_json(STAGE/'jobs',8)
    # Prepare MATLAB sources on the server even when the local fast tree is absent.
    MODEL.mkdir(parents=True,exist_ok=True)
    subprocess.run(['bash',str(HERE/'remote.sh'),'prepare'],check=True)
    sync([FAST/'race_constellation_run.m'],m.ROOT)
    generate()
    subprocess.run(['bash',str(HERE/'remote.sh'),'model'],check=True)
    checks={p.stem:f"addpath('{rel(RACE)}');race_parity('{rel(p)}',9600,3)" for p in [m.BASE,m.WIDE]}
    matlab_calls('replay-parity',checks)
    for label in checks:
        assert (OUT/f'replay-parity/{label}.log').read_text().count('PASS ')==3
    ssh(f"cd {rel(FAST)}; touch parity-passed search-parity-passed tx-parity-passed")


def baseline():
    use_server('replay-base')
    assert formal(m.BASE,'baseline',[.320,.318,.320])==[.3492,.32,.3122]
    reference('replay-off',{'final_rx':m.BASE})


def e1():
    use_server('replay-e1')
    rows=screen('e1',single(),4)
    m.write_json(OUT/'e1-picks.json',best(rows))
    use_server('replay-e1-more')
    resolve()
    use_server('replay-e1-paired')
    confirm()
    controls()


def e23():
    for label,group,n,bank in [('e2',e2(),5,53),('individual',individual(),5,54)]:
        use_server('replay-'+label)
        screen(label,group,n,bank)
    for label,group,bank,n in [('low',low(),55,4),('mix',mix(),55,4),('short',sweep(),56,5)]:
        use_server('replay-'+label)
        run(label,group,bank,n)
    use_server('replay-tune')
    evaluate_family(family(),'tune',57,8,[36,40,64,192])
    follow()


if __name__=='__main__':
    for step in sys.argv[1:]:
        {'environment':environment,'baseline':baseline,'e1':e1,'e23':e23}[step]()
