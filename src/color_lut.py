"""Generate Gamescope's SDR gamma-2.2 color look."""


def _clamp(value):
    return min(max(value, 0.0), 1.0)


def generate_cube(settings):
    lines = ['TITLE "Legion Color Control"', "LUT_3D_SIZE 17", "DOMAIN_MIN 0.0 0.0 0.0", "DOMAIN_MAX 1.0 1.0 1.0"]
    for blue in range(17):
        for green in range(17):
            for red in range(17):
                rgb = (red / 16, green / 16, blue / 16)
                luma = rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722
                result = []
                for channel, gain in zip(rgb, (settings["red"], settings["green"], settings["blue"])):
                    value = _clamp(luma + settings["saturation"] * (channel - luma))
                    value = _clamp(value * gain)
                    value = _clamp((value - 0.5) * settings["contrast"] + 0.5 + settings["brightness"])
                    result.append(_clamp(value ** (1 / settings["gamma"])))
                lines.append(" ".join(f"{channel:.7f}" for channel in result))
    return "\n".join(lines) + "\n"
