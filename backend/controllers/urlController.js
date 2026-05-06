import { exec } from "child_process";
import { title } from 'process';

export default async function getInfo(req, res){
    try {
        const { url } = req.body;

        exec(`yt-dlp -J ${url}`, (err, stdout) => {
            if(err){
                console.log(err.message);
                return res.status(500).json({error: err.message});
            }

            const data = JSON.parse(stdout);
            res.status(201).json({
                url: url,
                title: data.title,
                formats: data.formats.map(f => ({
                    format_id: f.format_id,
                    quality: f.format_note,
                    ext: f.ext
                }))
            })
        })




    }catch(err){
        console.log(err.message);
        res.status(500).json(
            {
                message: err.message
            }
        )
    }

}



export async function downlaod(req, res) {
    try {

        const { url } = req.body;
        const process = exec(`yt-dlp -o - ${url}`);

        res.setHeader("Content-Disposition", "attachment; filename=video.mp4")
        process.stdout.pipe(res);

    }catch(err){
        res.status(500).json({message: err.message});
    }
}