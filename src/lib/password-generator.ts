/** Passwords are generated locally with a cryptographically secure RNG.
 * Never fall back to Math.random: it is predictable and unsuitable for credentials.
 */
const LOWER="abcdefghijkmnopqrstuvwxyz";
const UPPER="ABCDEFGHJKLMNPQRSTUVWXYZ";
const DIGITS="23456789";
const SYMBOLS="!@#$%*-_";
const ALPHABETS=[LOWER,UPPER,DIGITS,SYMBOLS] as const;
const ALL=ALPHABETS.join("");

function secureIndex(exclusiveMax:number):number{
 if(!globalThis.crypto?.getRandomValues)throw new Error("Нет безопасного генератора случайных чисел");
 // Rejection sampling avoids modulo bias in random bytes.
 if(!Number.isInteger(exclusiveMax)||exclusiveMax<1||exclusiveMax>256)
  throw new Error("Недопустимый диапазон");
 const bound=256-(256%exclusiveMax);
 const byte=new Uint8Array(1);
 let value:number;
 do{
  globalThis.crypto.getRandomValues(byte);
  value=byte[0]!;
 }while(value>=bound);
 return value%exclusiveMax;
}

/** At least one of each character class, uniformly shuffled. */
export function generateSecurePassword(length=20):string{
 if(!Number.isInteger(length)||length<10||length>256)
  throw new Error("Длина пароля должна быть от 10 до 256 символов");
 const chars=ALPHABETS.map(group=>group[secureIndex(group.length)]!);
 while(chars.length<length)chars.push(ALL[secureIndex(ALL.length)]!);
 for(let i=chars.length-1;i>0;i--){
  const j=secureIndex(i+1);
  [chars[i],chars[j]]=[chars[j]!,chars[i]!];
 }
 return chars.join("");
}
