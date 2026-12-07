import { useId, useState } from "react";
import { Copy, Eye, EyeOff, RefreshCw } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { toast } from "@/lib/toast";
import { generateSecurePassword } from "@/lib/password-generator";

/** Reusable creation/reset field; never sends passwords before form submission. */
export function PasswordGeneratorField({
 label,value,onChange,disabled=false,placeholder="Не менее 10 символов",
}:{
 label:string;
 value:string;
 onChange:(value:string)=>void;
 disabled?:boolean;
 placeholder?:string;
}){
 const id=useId();
 const [revealed,setRevealed]=useState(false);
 const [generated,setGenerated]=useState(false);
 const generate=()=>{
  try{
   onChange(generateSecurePassword());
   setGenerated(true);
   setRevealed(true); // Admin needs to see/share the generated credential.
  }catch(error){
   toast.error(error instanceof Error?error.message:"Не удалось сгенерировать пароль");
  }
 };
 const copy=async()=>{
  if(!value)return;
  try{
   if(!navigator.clipboard?.writeText)throw new Error("Буфер обмена недоступен");
   await navigator.clipboard.writeText(value);
   toast.success("Пароль скопирован");
  }catch{
   toast.error("Не удалось скопировать пароль. Выделите его и скопируйте вручную.");
  }
 };
 return <div className="min-w-0 space-y-2">
  <label htmlFor={id} className="block text-sm">{label}</label>
  <div className="flex min-w-0 items-center gap-1.5">
   <Input id={id} required minLength={10} maxLength={256}
    autoComplete="new-password" type={revealed?"text":"password"}
    placeholder={placeholder} value={value} disabled={disabled}
    onChange={event=>{setGenerated(false);onChange(event.target.value);}}
    className="min-w-0 flex-1"/>
   <Button type="button" size="icon" variant="outline" className="shrink-0"
    disabled={disabled} onClick={()=>setRevealed(value=>!value)}
    aria-label={revealed?"Скрыть пароль":"Показать пароль"}
    title={revealed?"Скрыть пароль":"Показать пароль"}>
    {revealed?<EyeOff aria-hidden="true"/>:<Eye aria-hidden="true"/>}
   </Button>
   <Button type="button" size="icon" variant="outline" className="shrink-0"
    disabled={disabled||!value} onClick={()=>{void copy();}}
    aria-label="Скопировать пароль" title="Скопировать пароль">
    <Copy aria-hidden="true"/>
   </Button>
  </div>
  <Button type="button" size="sm" variant="outline"
   disabled={disabled} onClick={generate}>
   <RefreshCw aria-hidden="true"/> Сгенерировать пароль
  </Button>
  {generated&&<p className="text-xs text-muted-foreground" aria-live="polite">
   Сгенерирован надёжный пароль. Скопируйте и сохраните его в безопасном месте.
  </p>}
 </div>;
}
