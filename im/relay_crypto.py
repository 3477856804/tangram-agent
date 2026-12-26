from __future__ import annotations;import base64;import hashlib;import os;import secrets;from cryptography.exceptions import InvalidTag;from cryptography.hazmat.primitives import hashes,serialization;from cryptography.hazmat.primitives.asymmetric import x25519;from cryptography.hazmat.primitives.ciphers.aead import AESGCM;from cryptography.hazmat.primitives.kdf.hkdf import HKDF;__all__=['RelayCryptoError','generate_identity','derive_session','encrypt','decrypt','encode_blob','decode_blob']
class RelayCryptoError(RuntimeError):pass
def generate_identity()->dict:key=x25519.X25519PrivateKey.generate();priv=key.private_bytes(serialization.Encoding.Raw,serialization.PrivateFormat.Raw,serialization.NoEncryption());pub=key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw);return{'private_key':base64.b64encode(priv).decode('ascii'),'public_key':base64.b64encode(pub).decode('ascii'),'connect_code':secrets.token_hex(32)}
def _load_private(blob:str)->x25519.X25519PrivateKey:
	try:return x25519.X25519PrivateKey.from_private_bytes(decode_blob(blob))
	except(ValueError,TypeError)as exc:raise RelayCryptoError(f"私钥格式无效：{exc}")from exc
def _load_public(blob:str)->x25519.X25519PublicKey:
	try:return x25519.X25519PublicKey.from_public_bytes(decode_blob(blob))
	except(ValueError,TypeError)as exc:raise RelayCryptoError(f"公钥格式无效：{exc}")from exc
def derive_session(private_key:str,peer_public_key:str,connect_code:str)->bytes:
	if not connect_code or len(connect_code)<32:raise RelayCryptoError('连接码必须至少 32 个十六进制字符')
	priv=_load_private(private_key);peer=_load_public(peer_public_key);shared=priv.exchange(peer);salt=hashlib.sha256(b'tangram-relay-v1'+connect_code.encode('ascii')).digest();return HKDF(algorithm=hashes.SHA256(),length=32,salt=salt,info=b'tangram-relay-aes256gcm').derive(shared)
def encode_blob(data:bytes)->str:return base64.b64encode(data).decode('ascii')
def decode_blob(text:str)->bytes:
	try:return base64.b64decode(text,validate=True)
	except(ValueError,TypeError)as exc:raise RelayCryptoError(f"Base64 数据无效：{exc}")from exc
def encrypt(session_key:bytes,plaintext:bytes,aad:bytes=b'')->dict:
	if len(session_key)!=32:raise RelayCryptoError('会话密钥必须为 32 字节')
	nonce=os.urandom(12);sealed=AESGCM(session_key).encrypt(nonce,plaintext,aad);return{'nonce':encode_blob(nonce),'ciphertext':encode_blob(sealed)}
def decrypt(session_key:bytes,packet:dict,aad:bytes=b'')->bytes:
	if len(session_key)!=32:raise RelayCryptoError('会话密钥必须为 32 字节')
	try:nonce=decode_blob(packet['nonce']);sealed=decode_blob(packet['ciphertext']);return AESGCM(session_key).decrypt(nonce,sealed,aad)
	except(InvalidTag,KeyError,TypeError,ValueError)as exc:raise RelayCryptoError(f"解密失败：{exc}")from exc
