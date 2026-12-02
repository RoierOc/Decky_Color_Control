import { callable, definePlugin } from "@decky/api";
import { ButtonItem, PanelSection, PanelSectionRow, SliderField, staticClasses } from "@decky/ui";
import { useEffect, useRef, useState } from "react";

type Profile = "actual" | "neutral" | "custom";
type Settings = {
  saturation: number;
  brightness: number;
  contrast: number;
  gamma: number;
  red: number;
  green: number;
  blue: number;
};
type State = { profile: Profile; settings: Settings };
type Result = State & { ok: boolean; daemon: { active: boolean; error: string | null } };

const readState = callable<[], Result>("get_state");
const writeState = callable<[settings: State], Result>("set_state");
const neutral: Settings = {
  saturation: 1, brightness: 0, contrast: 1, gamma: 1, red: 1, green: 1, blue: 1,
};
const controls: { key: keyof Settings; label: string; min: number; max: number }[] = [
  { key: "saturation", label: "Saturación", min: 0, max: 250 },
  { key: "brightness", label: "Brillo", min: -25, max: 25 },
  { key: "contrast", label: "Contraste", min: 50, max: 150 },
  { key: "gamma", label: "Gamma", min: 50, max: 200 },
  { key: "red", label: "Rojo", min: 50, max: 150 },
  { key: "green", label: "Verde", min: 50, max: 150 },
  { key: "blue", label: "Azul", min: 50, max: 150 },
];
const profileNames: Record<Profile, string> = {
  actual: "Mi color actual", neutral: "Neutro", custom: "Personalizado",
};

function Content() {
  const [state, setState] = useState<State | null>(null);
  const [daemon, setDaemon] = useState<Result["daemon"]>({ active: false, error: null });
  const [error, setError] = useState<string | null>(null);
  const pending = useRef<ReturnType<typeof setTimeout> | null>(null);
  const latest = useRef<State | null>(null);
  const writes = useRef<Promise<void>>(Promise.resolve());
  const loaded = useRef(false);
  const revision = useRef(0);

  function persist(next: State) {
    writes.current = writes.current.then(async () => {
      try {
        const result = await writeState(next);
        if (latest.current === next) {
          setDaemon(result.daemon);
          setError(result.ok ? null : result.daemon.error || "No se guardaron los ajustes");
          if (result.ok) {
            setState({ profile: result.profile, settings: result.settings });
            latest.current = null;
          }
        }
      } catch (cause) {
        if (latest.current === next) setError(`No se guardaron los ajustes: ${String(cause)}`);
      }
    });
  }

  function change(next: State, immediate = false) {
    revision.current += 1;
    latest.current = next;
    setState(next);
    setError(null);
    if (pending.current) clearTimeout(pending.current);
    pending.current = null;
    if (immediate) persist(next);
    else pending.current = setTimeout(() => { pending.current = null; persist(next); }, 300);
  }

  useEffect(() => {
    let mounted = true;
    readState().then(result => {
      if (!mounted || loaded.current || latest.current) return;
      loaded.current = true;
      setState({ profile: result.profile, settings: result.settings });
      setDaemon(result.daemon);
      setError(result.ok ? null : result.daemon.error || "Ajustes inválidos");
    }).catch(cause => {
      if (mounted && !loaded.current && !latest.current) setError(`No se pudo cargar el color: ${String(cause)}`);
    });
    const interval = setInterval(() => {
      const readRevision = revision.current;
      const editingAtStart = latest.current !== null;
      readState().then(result => {
        if (!mounted) return;
        setDaemon(result.daemon);
        if (editingAtStart || latest.current || readRevision !== revision.current) return;
        loaded.current = true;
        setState({ profile: result.profile, settings: result.settings });
        setError(result.ok ? null : result.daemon.error || "Ajustes inválidos");
      }).catch(cause => {
        if (mounted) setDaemon({ active: false, error: `Servicio no disponible: ${String(cause)}` });
      });
    }, 3000);
    return () => {
      mounted = false;
      clearInterval(interval);
      if (pending.current) {
        clearTimeout(pending.current);
        pending.current = null;
        if (latest.current) persist(latest.current);
      }
    };
  }, []);

  const status = error || daemon.error || (daemon.active ? "Color aplicado en Gamescope" : "Servicio de color inactivo");
  return <>
    <PanelSection title="Estado">
      <PanelSectionRow><div role="status">{status}</div></PanelSectionRow>
      {state && <PanelSectionRow><div>Perfil: {profileNames[state.profile]}</div></PanelSectionRow>}
    </PanelSection>
    {state && <PanelSection title="Color SDR">
      {controls.map(control => <PanelSectionRow key={control.key}>
        <SliderField
          label={`${control.label}: ${state.settings[control.key].toFixed(2)}`}
          value={Math.round(state.settings[control.key] * 100)}
          min={control.min}
          max={control.max}
          step={1}
          onChange={value => change({ profile: "custom", settings: { ...state.settings, [control.key]: value / 100 } })}
        />
      </PanelSectionRow>)}
      <PanelSectionRow><ButtonItem layout="below" onClick={() => change({ profile: "actual", settings: { ...neutral, saturation: 2 } }, true)}>Mi color actual</ButtonItem></PanelSectionRow>
      <PanelSectionRow><ButtonItem layout="below" onClick={() => change({ profile: "neutral", settings: { ...neutral } }, true)}>Neutro</ButtonItem></PanelSectionRow>
    </PanelSection>}
  </>;
}

export default definePlugin(() => ({
  name: "Legion Color Control",
  titleView: <div className={staticClasses.Title}>Legion Color Control</div>,
  content: <Content />,
  icon: <div>◐</div>,
}));
