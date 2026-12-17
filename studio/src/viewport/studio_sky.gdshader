shader_type sky;

// Procedural studio environment with optional equirectangular Sky HDRI and
// volumetric-style layered clouds. LIGHT0_* follows the DirectionalLight3D that
// owns SKY_MODE_LIGHT_AND_SKY so the sun disc and cloud scattering track the
// real key light.
//
// IMPORTANT: this shader must never read the TIME or POSITION built-ins. With a
// 256 px radiance map Godot then switches the sky to PROCESS_MODE_REALTIME,
// which on Forward+ re-renders the radiance octmap and runs the compute
// octmap downsample/filter every single frame. On Mali (e.g. G715) that compute
// path faults the GPU (VK_ERROR_DEVICE_LOST) during live render and exports.
// Cloud motion is driven by `cloud_time`, which the viewport sets from the
// document clock, so renders are deterministic and the sky only updates when
// the clouds actually move.

uniform vec3 zenith_color = vec3(0.10, 0.10, 0.10);
uniform vec3 horizon_color = vec3(0.26, 0.26, 0.26);
uniform vec3 ground_color = vec3(0.04, 0.04, 0.04);
uniform vec3 glow_color = vec3(0.34, 0.34, 0.34);
uniform float glow_strength = 0.30;
uniform float disc_brightness = 2.2;
uniform float halo_gain = 0.10;
uniform float halo_angle = 0.18;

// Sky HDRI panorama parameters.
uniform bool use_hdri = false;
uniform sampler2D hdri_texture : filter_linear_mipmap, repeat_enable;
uniform float hdri_exposure = 1.0;
uniform float hdri_rotation = 0.0;
uniform bool hdri_is_srgb = false;

// Volumetric-style sky clouds.
uniform bool clouds_enabled = false;
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.48;
uniform float cloud_density : hint_range(0.0, 2.0) = 0.72;
uniform float cloud_speed : hint_range(0.0, 0.2) = 0.025;
// Seconds on the document clock (set by EditorView). Replaces TIME.
uniform float cloud_time = 0.0;

float hash21(vec2 p) {
	vec2 q = mod(p, 289.0);
	vec3 r = mod(vec3(q.xyx) * vec3(0.1031, 0.1030, 0.0973), 1.0);
	r += dot(r, r.yzx + 33.33);
	return fract((r.x + r.y) * r.z);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm_clouds(vec2 p) {
	float value = 0.0;
	float amp = 0.5;
	mat2 rot = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	vec2 q = mod(p, 289.0);
	for (int i = 0; i < 4; i++) {
		value += amp * value_noise(q);
		q = mod(rot * q * 2.03 + vec2(13.7, 7.3), 289.0);
		amp *= 0.5;
	}
	return value;
}

vec3 sample_hdri(vec3 dir) {
	float s = sin(hdri_rotation);
	float c = cos(hdri_rotation);
	vec3 rotated = vec3(dir.x * c - dir.z * s, dir.y, dir.x * s + dir.z * c);
	float u = atan(rotated.z, rotated.x) / 6.28318530718 + 0.5;
	float v = acos(clamp(rotated.y, -1.0, 1.0)) / 3.14159265359;
	vec3 sample_rgb = texture(hdri_texture, vec2(u, v)).rgb;
	if (hdri_is_srgb) {
		sample_rgb = pow(max(sample_rgb, vec3(0.0)), vec3(2.2));
	}
	return sample_rgb * hdri_exposure;
}

void sky() {
	vec3 color;
	if (use_hdri) {
		color = sample_hdri(normalize(EYEDIR));
	} else {
		float height = EYEDIR.y;
		color = mix(horizon_color, zenith_color, smoothstep(0.0, 0.72, height));
		color = mix(ground_color, color, smoothstep(-0.30, 0.015, height));

		// A soft pool of light behind the working area adds depth without acting
		// as a second sun.
		float facing = max(0.0001, 1.0 - length(EYEDIR.xz));
		color += glow_color * pow(facing, 3.0) * glow_strength;

		if (LIGHT0_ENABLED) {
			float angle = acos(clamp(dot(EYEDIR, LIGHT0_DIRECTION), -1.0, 1.0));
			float disc_radius = max(LIGHT0_SIZE, 0.030);
			vec3 disc_color = LIGHT0_COLOR * LIGHT0_ENERGY * disc_brightness;

			// Atmospheric Mie horizon scatter aligned to the key sun direction.
			float horizon_band = exp(-abs(EYEDIR.y) * 5.2);
			float sun_align = pow(max(dot(normalize(EYEDIR), normalize(LIGHT0_DIRECTION)), 0.0001), 3.0);
			color += LIGHT0_COLOR * LIGHT0_ENERGY * horizon_band * (0.045 + 0.14 * sun_align);

			// The visible sun core. The radius is clamped so the disc stays
			// legible when the light's shadow-softening angle is small.
			float core = 1.0 - smoothstep(disc_radius * 0.55, disc_radius, angle);
			color += disc_color * core;

			// A wide, low-brightness halo keeps the sun readable against the
			// lifted gradient without becoming a second light source.
			float halo = max(0.0001, 1.0 - smoothstep(0.0, halo_angle * 1.35, angle));
			color += disc_color * pow(halo, 1.4) * halo_gain;
		}
	}

	if (clouds_enabled && EYEDIR.y > 0.02) {
		float horizon_fade = smoothstep(0.02, 0.26, EYEDIR.y);
		vec2 cloud_uv = EYEDIR.xz / (EYEDIR.y + 0.28) * 1.25;
		vec2 wind = vec2(mod(cloud_time * cloud_speed, 289.0), mod(cloud_time * cloud_speed * 0.35, 289.0));
		float n = fbm_clouds(cloud_uv + wind);
		float threshold = mix(0.74, 0.26, clamp(cloud_coverage, 0.0, 1.0));
		float shape = smoothstep(threshold, threshold + 0.30, n);
		float alpha = clamp(shape * cloud_density * horizon_fade, 0.0, 0.96);

		vec3 sun_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : normalize(vec3(0.4, 0.6, 0.5));
		vec3 sun_col = LIGHT0_ENABLED ? (LIGHT0_COLOR * clamp(LIGHT0_ENERGY, 0.2, 3.0)) : vec3(1.0);
		float sun_dot = max(dot(normalize(EYEDIR), sun_dir), 0.0001);
		// Henyey-Greenstein-like forward scattering for cloud silver lining.
		float scatter = pow(sun_dot, 6.0) * 0.75 + pow(sun_dot, 2.0) * 0.25;
		float self_shadow = 1.0 - smoothstep(threshold, threshold + 0.35, fbm_clouds(cloud_uv + wind + sun_dir.xz * 0.18));
		vec3 cloud_lit = mix(vec3(0.32, 0.34, 0.38), vec3(0.96, 0.97, 1.0) * sun_col, clamp(0.35 + self_shadow * 0.65, 0.0, 1.2));
		cloud_lit += sun_col * scatter * 0.55;
		color = mix(color, cloud_lit, alpha);
	}

	COLOR = color;
}
