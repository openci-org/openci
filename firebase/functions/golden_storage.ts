export const goldenBucketName = (project: string) => project + "-openci-goldens";
export const sourceObject = (id: string, hash: string) => "sources/" + id + "/" + hash;
export const resultObject = (id: string, run: string) => "results/" + id + "/" + run;
