"""Read-only HTTPS/OAuth transport smoke. Never signs in or saves a trade."""
import urllib.request,urllib.error,urllib.parse,json,hashlib,base64,sys
origin=sys.argv[1].rstrip('/')
assert origin.startswith('https://')
def req(path,data=None,ctype='application/json'):
 b=None if data is None else (json.dumps(data).encode() if isinstance(data,dict) else data.encode())
 try:r=urllib.request.urlopen(urllib.request.Request(origin+path,data=b,headers={'Content-Type':ctype} if b else {}),timeout=30)
 except urllib.error.HTTPError as e:r=e
 return r.status,r.headers,r.read()
s,h,b=req('/');assert s==200 and b'T-Journal' in b;print('PASS home HTTPS')
s,h,b=req('/mcp',{'jsonrpc':'2.0','id':1,'method':'initialize'});assert s==401 and origin+'/.well-known/oauth-protected-resource' in h['WWW-Authenticate'];print('PASS MCP HTTPS authentication challenge')
s,h,b=req('/.well-known/oauth-authorization-server');j=json.loads(b);assert s==200 and j['issuer']==origin;print('PASS stable OAuth issuer')
s,h,b=req('/.well-known/oauth-protected-resource');assert s==200 and json.loads(b)['resource']==origin+'/mcp'
callback='https://chatgpt.com/connector_platform/oauth/callback'
s,h,b=req('/oauth/register',{'redirect_uris':[callback],'client_name':'Transport check','token_endpoint_auth_method':'none'});assert s in (200,201)
client=json.loads(b)['client_id'];challenge=base64.urlsafe_b64encode(hashlib.sha256(b'synthetic-https-pkce-verifier-00000000000000000').digest()).decode().rstrip('=')
s,h,b=req('/oauth/authorize?'+urllib.parse.urlencode(dict(client_id=client,redirect_uri=callback,response_type='code',code_challenge=challenge,code_challenge_method='S256',state='transport-check')));assert s==200 and b'password' in b and 'Secure' in h['Set-Cookie'];print('PASS OAuth sign-in page')
s,h,b=req('/oauth/token','grant_type=authorization_code&code=invalid','application/x-www-form-urlencoded');assert s==400
s,h,b=req('/api/trades');assert s==401;print('PASS anonymous API access denied')
