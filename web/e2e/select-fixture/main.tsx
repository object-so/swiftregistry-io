import { useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { Select } from "../../components/Select";
import "../../app/globals.css";

const params = new URLSearchParams(location.search);
const locale = params.get("locale") ?? "en";
document.documentElement.lang = locale;
document.documentElement.dataset.theme = params.get("theme") ?? "dark";
const mode = params.get("mode") ?? "long";
const label = locale === "ko" ? "프로젝트" : locale === "ja" ? "プロジェクト" : "Project";
const sentence = locale === "ko" ? "여백과 긴 선택 항목의 줄바꿈을 확인합니다 " : locale === "ja" ? "長い選択項目の折り返しと余白を確認します " : "Verify wrapping and spacing of long option labels ";
const options = Array.from({ length: 30 }, (_, index) => ({ value: `v${index}`, label: `${index === 0 ? "Alpha" : index === 2 ? "Beta" : "Item"} ${index}${mode === "short" ? "" : " — " + sentence.repeat(3)}`, disabled: index === 1 }));

function Fixture() {
  const dialog = useRef<HTMLDialogElement>(null);
  const [loaded, setLoaded] = useState(mode !== "async");
  const [chosen, setChosen] = useState("");
  const control = <form aria-label="Fixture form" style={{ width: 280, maxWidth: "100%" }}>
    <p id="help">{sentence}</p>
    <Select locale={locale} label={label} name="selection" className="w-full" defaultValue="v0" options={mode === "empty" || !loaded ? [] : options}
      disabled={mode === "disabled"} aria-invalid={mode === "error"} aria-describedby="help" onValueChange={setChosen} />
    <button type="reset" style={{ margin: 12 }}>Reset</button><button type="button">After</button>
    <output data-testid="chosen">{chosen}</output>
  </form>;
  return <main style={{ padding: 24, minHeight: 1200 }}>
    <h1>Select browser fixture</h1>
    {mode === "nested" ? <><button onClick={() => dialog.current?.showModal()}>Open parent</button>
      <dialog ref={dialog} aria-label="Parent" style={{ width: 340, maxWidth: "calc(100% - 32px)", height: 260, padding: 24, overflow: "hidden", transform: "scale(.9)", margin: "auto" }}>{control}</dialog></> : control}
    {mode === "async" && <button onClick={() => setLoaded(true)}>Load options</button>}
  </main>;
}
createRoot(document.getElementById("root")!).render(<Fixture />);
