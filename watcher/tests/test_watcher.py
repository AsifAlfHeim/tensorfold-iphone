from datetime import datetime, timezone, timedelta
import hashlib
import hmac
import json
import pytest
import daemon
from core import Election, Indicators, Tick, Shadow, Packet, market_hours
from feeds import normalize

def tick(p, v=10, minutes=0):
    return Tick('SPY',p,v,datetime(2026,12,24,14,30,tzinfo=timezone.utc)+timedelta(minutes=minutes))

def test_priority_and_expiration():
    e=Election()
    assert e.heartbeat('proled',0)['leader']=='proled'
    assert e.heartbeat('rogster',1)['leader']=='rogster'
    assert e.heartbeat('studio',2)['leader']=='studio'
    assert e.heartbeat('proled',15)['leader']=='proled'

def test_gaming_yield(tmp_path, monkeypatch):
    flag=tmp_path/'GAMING.flag'; monkeypatch.setattr(daemon,'GAMING',flag)
    assert not daemon.gaming('rogster')
    flag.touch()
    assert daemon.gaming('rogster')
    assert not daemon.gaming('studio')
    e=Election(); e.heartbeat('proled',0); e.heartbeat('rogster',1)
    assert e.heartbeat('rogster',2,True)['leader']=='proled'
    assert e.heartbeat('rogster',3,False)['leader']=='rogster'

def test_math():
    i=Indicators(); i.update(tick(100)); s=i.update(tick(110,30,1))
    assert s['vwap']==107.5
    assert s['ema9']==102
    assert s['ema20']==pytest.approx(100+20/21)
    assert s['orb_high']==110 and s['orb_low']==100
    assert s['rvol']==.02
    s=i.update(tick(120,10,15))
    assert s['orb_high']==110 and s['orb_ready']

def test_atr_and_reset():
    i=Indicators()
    for n in range(16): s=i.update(tick(100+n,10,n))
    assert s['atr']==pytest.approx((13/14*13+1)/14)
    s=i.update(Tick('SPY',200,10,tick(100).timestamp+timedelta(days=1)))
    assert s['vwap']==200 and s['atr'] is None

def test_order_validation():
    i=Indicators(); i.update(tick(100,minutes=2))
    with pytest.raises(ValueError): i.update(tick(101))

def test_shadow():
    shadow=Shadow(); i=Indicators()
    for p in (100,110,120,70): rows=shadow.update(i.update(tick(p)))
    ema=next(r for r in rows if r['strategy']=='ema')
    assert ema['pnl']==-40 and ema['trades']==1 and ema['win_rate']==0
    assert ema['max_drawdown']==50

def test_signature_and_test_event():
    body, headers=daemon.signed({'event_type':'test'},'secret',123)
    assert json.loads(body)=={'event_type':'test'}
    expected=hmac.new(b'secret',b'123.'+body,hashlib.sha256).hexdigest()
    assert headers['Stripe-Signature']=='t=123,v1='+expected

def test_packet():
    p=Packet('1','Headline','https://example.com','2026-12-24','up',.7,'high','test')
    result=json.loads(json.dumps(p.serialize()))
    assert result['packet']['confidence']==.7
    assert '# Headline' in result['markdown']
    p.confidence=2
    with pytest.raises(ValueError): p.serialize()

@pytest.mark.parametrize('hour,minute,expected',[(14,0,True),(21,14,True),(21,15,False),(13,59,False)])
def test_hours(hour,minute,expected):
    assert market_hours(datetime(2026,12,24,hour,minute,tzinfo=timezone.utc))==expected

def test_adapters():
    assert next(normalize('finnhub',{'data':[{'s':'SPY','p':100,'v':10,'t':1000}]})).price==100
    assert next(normalize('alpaca',[{'T':'t','S':'SPY','p':100,'s':10,'t':'2026-12-24T14:30:00Z'}])).volume==10
    assert next(normalize('tradier',{'type':'trade','symbol':'SPY','price':100,'size':10,'date':1000})).symbol=='SPY'

async def test_fail_closed_and_authenticated_snapshot(monkeypatch):
    import httpx
    import time
    monkeypatch.setenv('MACHINE_ID','studio')
    monkeypatch.setenv('ALENA_URL','https://alena.example')
    monkeypatch.setenv('ALENA_TOKEN','test-token')
    requests=[]
    def handle(request):
        requests.append(request)
        return httpx.Response(200,json={})
    async with httpx.AsyncClient(transport=httpx.MockTransport(handle)) as client:
        d=daemon.Daemon(client)
        await d.post('/api/market',{'price':100})
        assert not requests
        d.deadline=time.monotonic()+5; d.epoch=3
        await d.post('/api/market',{'price':100})
        assert json.loads(requests[0].content)['epoch']==3
        assert requests[0].headers['Authorization']=='Bearer test-token'
        d.deadline=0
        await d.alert({'event_type':'test'})
        assert len(requests)==1
