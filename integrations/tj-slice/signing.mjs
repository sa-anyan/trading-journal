import {createHmac,timingSafeEqual} from 'node:crypto';
function signature(payload,secret){if(!secret||secret.length<32)throw Error('Development signing key is not configured');return createHmac('sha256',secret).update('tj-draft-v1\0'+payload).digest('base64url');}
export function verifyDraft(token,owner,secret,now=Date.now()){
 if(typeof token!=='string'||token.length>100000)throw Error('Invalid draft token');const [payload,sig,...rest]=token.split('.');if(rest.length||!payload||!sig)throw Error('Invalid draft token');const expected=signature(payload,secret);const a=Buffer.from(sig),b=Buffer.from(expected);if(a.length!==b.length||!timingSafeEqual(a,b))throw Error('Draft signature does not match');const decoded=JSON.parse(Buffer.from(payload,'base64url').toString('utf8'));if(decoded.owner_id!==owner||decoded.expires_at<now)throw Error('Draft expired or belongs to another account; draft again');return decoded.card;
}

export function signToken(card,owner_id,secret,now=Date.now()){const payload=Buffer.from(JSON.stringify({owner_id,expires_at:now+24*3600000,card})).toString('base64url');return payload+'.'+signature(payload,secret);}
