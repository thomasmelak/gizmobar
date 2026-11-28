import { definePlugin, ui, fmt } from "@gizmobar/sdk";

// USB, a little flash drive who acts out what the Mac is doing: he sleeps
// on a low battery, dances while music plays, runs when the CPU is busy and
// idles otherwise. Plugged in, he sits down with a cable in his connector
// while he charges, hops when full, and keeps the cable on while he dances.
// He takes his colors from the theme. Click him to wave; open the popover
// to orbit around him.
// The model is models/usb.glb (rebuild it with models/make_usb.py).
//
//   [plugins.status-pet]
//   charging = false   # turn the charging looks off

interface Config { charging?: boolean }

export default definePlugin<Config>({
  id: "status-pet",
  setup(ctx) {
    const cpu = ctx.use("cpu", { every: "2s" });
    const power = ctx.use("power");
    const media = ctx.use("media");
    const chargeLooks = ctx.config.charging !== false;

    const mood = (): string => {
      const p = power.value;
      const plugged = chargeLooks && !!p && (p.charging || p.external);
      if (p && p.percent < 15 && !p.charging && !p.external) return "sleep";
      if (media.value?.playing) return plugged ? "dance-charging" : "dance";
      if ((cpu.value?.usage ?? 0) > 0.8) return "run";
      if (plugged) return p!.percent >= 100 && !p!.charging ? "happy" : "charge";
      return "idle";
    };

    const caption = (m: string): string =>
      ({
        sleep: `Battery ${power.value?.percent ?? 0}%. Plug me in.`,
        dance: `Dancing to ${media.value?.title ?? "something"}`,
        "dance-charging": `Dancing to ${media.value?.title ?? "something"}, charging at ${power.value?.percent ?? 0}%`,
        run: `CPU at ${fmt.percent(cpu.value?.usage ?? 0)}`,
        charge: `Charging, ${power.value?.percent ?? 0}%`,
        happy: "Fully charged",
        idle: "All quiet",
      })[m] ?? "";

    // USB wears the theme: his stick in the icon color, stripe and feet in
    // the accent, face and label in the label color, lights in "good".
    const themeParts = {
      Body: { color: "theme.icon" },
      Head: { color: "theme.icon" },
      Stripe: { color: "theme.accent" },
      FootL: { color: "theme.accent" },
      FootR: { color: "theme.accent" },
      EyeL: { color: "theme.label" },
      EyeR: { color: "theme.label" },
      Mouth: { color: "theme.label" },
      Label: { color: "theme.label" },
      Antenna: { color: "theme.good" },
      ChestLight: { color: "theme.good" },
    } as const;
    return () => {
      const m = mood();
      return ui.scene({
        model: "models/usb.glb",
        parts: themeParts,
        size: 28,
        look: "toon",
        animation: { clip: m, loop: true, blend: 0.3 },
        camera: { yaw: 20 },
        caption: caption(m),
        onClick: () => ctx.scene.play("wave", { once: true }),
        popover: { size: 240, orbit: true },
      });
    };
  },
});
