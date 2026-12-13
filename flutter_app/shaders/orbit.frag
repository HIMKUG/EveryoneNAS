#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec2 uPivot;
uniform float uRadius;
uniform float uRoll;
uniform float uSunAngle;
uniform float uLight;
out vec4 fragColor;

// Value noise in planet space. The lighting terminator moves independently.
float hash(vec2 p) {
    vec3 q = fract(p.xyx * vec3(.1031, .11369, .13787));
    q += dot(q, q.yzx + 19.19);
    return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
    vec2 i = floor(p), w = fract(p);
    w = w*w*(3.0 - 2.0*w);
    return mix(mix(hash(i), hash(i + vec2(1., 0.)), w.x),
               mix(hash(i + vec2(0., 1.)), hash(i + vec2(1., 1.)), w.x), w.y);
}

float clouds(vec2 p) {
    mat2 rot = mat2(1.66,1.29,-1.29,1.66);
    float f = noise(p) * .48;
    p = rot*p;
    f += noise(p) * .27;
    p = rot*p;
    f += noise(p) * .15;
    p = rot*p;
    f += noise(p) * .10;
    return f;
}

vec3 starField(vec2 p, float scale) {
    vec2 grid = p*scale;
    vec2 i = floor(grid);
    float seed = hash(i);
    vec2 d = fract(grid) - .18 - vec2(hash(i+42.),hash(i-31.))*.64;
    float r = dot(d,d);
    float light = smoothstep(.78,1., seed);
    return mix(vec3(.64,.81,1.),vec3(1.,.9,.7),hash(i+32.)) *
        (max(0.,1. - 350.*r) + .12*max(0.,1. - 40.*r))*light*light;
}

void main() {
    vec2 pos = FlutterFragCoord().xy;
    float unit = min(uSize.x,uSize.y);
    float t = uTime;
    float s = sin(uRoll), c = cos(uRoll);
    vec2 local = mat2(c,-s,s,c) * (pos-uPivot);
    vec2 q = local - vec2(0.,uRadius);
    float dist = length(q);
    float altitude = (dist-uRadius)/unit;
    vec2 star = vec2(sin(uSunAngle),-cos(uSunAngle));
    vec2 delta = (q-star*uRadius)/unit;
    float distanceToSun = length(delta);
    float rise = smoothstep(.2,.55,t);
    float flash = exp(-pow(abs(t - .477)*13.,2.));
    vec3 col;
    if (altitude > 0.) {
        vec2 p = (pos - .5*uSize)/unit;
        float drift = 1.-smoothstep(0.,.65,t);
        vec2 sky = p + vec2(.069,.012)*drift - vec2(.008,.014)*t;
        float cloud = clouds(sky*3.7+12.);
        float streak = exp(-abs(sky.y-.55*sky.x+.39+cloud*.25)*6.);
        col = mix(vec3(.002,.004,.013),vec3(.015,.056,.128),cloud*cloud);
        col += vec3(.08,.13,.21)*streak*cloud*cloud;
        col += .60*starField(sky,46.) + .28*starField(sky,83.);
        col *= smoothstep(.0,.17,altitude)*.68+.32;
        // Distant satellite, back-lit from the same star as the foreground.
        vec2 moon = (p - vec2(.33*uSize.x/unit + .13*drift, -.30-.06*drift))/.059;
        float l = length(moon);
        if (l < 1.08) {
            float z = sqrt(max(0.,1.-dot(moon,moon)));
            float limb = max(0.,dot(vec3(moon,z),vec3(-.58,.39,-.7)));
            float terrain = clouds(moon*6.+z*3.);
            vec3 regolith = mix(vec3(.017,.028,.052),vec3(.72,.82,1.),limb*terrain);
            col = mix(regolith,col,smoothstep(.978,1.02,l));
            col += vec3(.19,.26,.42)*limb*exp(-abs(l-1.)*40.);
        }
    } else {
        vec2 xy = q/uRadius;
        float z = sqrt(max(0.,1.-dot(xy,xy)));
        vec3 n = vec3(xy,z);
        vec2 land = vec2(xy.x, z+.18*xy.y);
        land.x += .063*t+.09*smoothstep(0.,.58,t);
        vec2 uv = land*8.;
        float continent = clouds(uv + 7.);
        float ridge = noise(uv*9.);
        float coast = smoothstep(.45,.54,continent + .09*ridge);
        float weather = clouds(uv*3.+vec2(continent*2.,-.4*t));
        float cloud = smoothstep(.39,.76,weather+ridge*.084);
        float illumination = dot(n,normalize(vec3(star*.28,-1.)));
        float sunward = .24+.76*exp(-distanceToSun*3.);
        float daylight = smoothstep(-.09,.27,illumination);
        vec3 ocean = vec3(.003,.012,.032);
        vec3 rock = vec3(.013,.038,.068)*(.19+ridge);
        col = mix(ocean,rock,coast);
        col += vec3(.05,.097,.162)*cloud*cloud*(.9+.1*ridge);
        col += (vec3(.1,.23,.37)+vec3(.54,.58,.6)*cloud)*sunward*daylight;
        // City lights follow coastlines and disappear beneath cloud cover.
        float clusters = smoothstep(.52,.79,clouds(uv * 4.+45.)) * coast;
        float lights = smoothstep(.78,.99,noise(uv*127.));
        col += vec3(1.,.605,.283)*clusters*(lights*1.72+.09)*(.96-.89*cloud)*(1.-daylight);
    }

    float a = abs(altitude);
    vec3 edge = mix(vec3(.056,.25,.74),vec3(.26,.75,1.),exp(-distanceToSun*2.6));
    col += edge*(.10+.88*uLight)*(exp(-a*16.)*.27+exp(-a*77.)*.58);
    col += vec3(.71,.92,1.)*exp(-a*365.)*(.23+.72*uLight);
    // Anamorphic diffraction is locked to the camera rather than the planet.
    vec2 flare = mat2(c,s,-s,c) * delta;
    float exposure = uLight*(.67+flash*1.34);
    float farGlow = exp(-distanceToSun*4.1);
    float halo = exp(-distanceToSun*14.);
    float spike = exp(-abs(flare.y)*(270. - 190.*flash))*exp(-abs(flare.x)*3.2);
    float rays = .95 + .05*sin(32.*atan(flare.y,flare.x+.00001));
    col += exposure * (vec3(.19,.5,1.)*farGlow*.65
            + vec3(1.,.76,.55)*halo*rays*(1.+rise*.66)
            + vec3(.46,.79,1.)*spike*.78
            + vec3(1.,.96,.91)*exp(-distanceToSun*56.)*3.);
    col += flash * vec3(.22,.48,.72) * exp(-abs(flare.y)*4.);
    float vignette = dot(pos/uSize-.5,pos/uSize-.5);
    col *= 1.-vignette*.96;
    col += (hash(pos)-.5)/194.;
    fragColor = vec4(max(col,vec3(0.)),1.);
}
