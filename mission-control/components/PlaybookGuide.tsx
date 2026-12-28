"use client";
import {useEffect,useId,useRef,useState} from "react";
import {createPortal} from "react-dom";
import {groups, topics} from "./playbookData";

function Guide({topicId,compact=false,label}:{topicId?:string;compact?:boolean;label?:string}) {
  const topic=topics.find(t=>t.id===topicId)??topics[0];
  const dialog=useRef<HTMLDialogElement>(null);
  const heading=useId();
  const [open,setOpen]=useState(false);
  const [full,setFull]=useState(!compact);
  const [group,setGroup]=useState(topic.group);
  const [query,setQuery]=useState("");
  useEffect(()=>{
    if(!open)return;
    const el=dialog.current;
    el?.showModal();
    return ()=>el?.close();
  },[open]);
  const search=query.trim().toLowerCase();
  const list=full?topics.filter(t=>search?[t.title,t.what,t.watch,t.trigger,groups[t.group]].join(" ").toLowerCase().includes(search):t.group===group):[topic];
  return <>
    <button type="button" className={compact?"guide-help":"guide-open"} aria-haspopup="dialog" aria-label={compact?"About "+(label??topic.title):label??"Guide"} onClick={()=>{setFull(!compact);setGroup(topic.group);setQuery("");setOpen(true)}}>{compact?"?":label??"Guide"}</button>
    {open&&createPortal(<dialog ref={dialog} className={"playbook "+(full?"full":"")} aria-labelledby={heading} onClose={()=>setOpen(false)} onClick={e=>{if(e.target===e.currentTarget)dialog.current?.close()}}>
      <div className="guide-body">
        <div className="row"><h2 id={heading}>{full?"Playbook & Indicator Guide":topic.title}</h2><button onClick={()=>dialog.current?.close()}>Close</button></div>
        {full&&<><input autoFocus aria-label="Search all guide topics" placeholder="Search all topics" value={query} onChange={e=>setQuery(e.target.value)}/>
          <div className="seg">{groups.map((g,i)=><button key={g} aria-pressed={!search&&group===i} className={!search&&group===i?"on":""} onClick={()=>{setGroup(i);setQuery("")}}>{g}</button>)}</div></>}
        {!list.length&&<p>No matching topics.</p>}
        {list.map(t=><article key={t.id}>
          {full&&<h3>{t.title}</h3>}
          {t.group===2&&<strong className="amber">Shadow only · no live entries</strong>}
          <dl><dt>What it measures</dt><dd>{t.what}</dd><dt>What we're watching for</dt><dd>{t.watch}</dd><dt>Entry / Trim / Stop trigger</dt><dd>{t.trigger}</dd>{t.whyParked&&<><dt>Why it is parked</dt><dd>{t.whyParked}</dd></>}{t.promotion&&<><dt>What promotes it</dt><dd>{t.promotion}</dd></>}</dl>
        </article>)}
        {!full&&<button onClick={()=>{setFull(true);requestAnimationFrame(()=>dialog.current?.querySelector("input")?.focus())}}>Open Full Guide</button>}
      </div>
    </dialog>,document.body)}
  </>;
}
export function InfoPopover(props:{topicId:string;label?:string}) {return <Guide compact {...props}/>;}
export function PlaybookGuideModal({label}:{label?:string}) {return <Guide label={label}/>;}
