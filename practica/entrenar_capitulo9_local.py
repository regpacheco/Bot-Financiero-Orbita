import json
import os
from pathlib import Path
import shutil
import sys

root = Path(__file__).resolve().parents[1]
work = root / 'bridge' / '.runtime' / 'entrenamiento-capitulo9'
work.mkdir(parents=True, exist_ok=True)
os.chdir(work)
notebook = json.loads((root / 'practica' / 'Capitulo_9_exportar_a_Orbita.ipynb').read_text())
scope = {'__name__': '__main__'}
for i in [1,2,3,4,5,6,8,10]:
    code = ''.join(notebook['cells'][i]['source'])
    if i == 8:
        code = code.split('bloques = np.array_split')[0]
        code = '''
class Reporte(keras.callbacks.Callback):
    def on_epoch_end(self, epoch, logs=None):
        if (epoch+1) % 100 == 0:
            print(f"Época {epoch+1} · pérdida {(logs or {}).get('loss', float('nan')):.8g}", flush=True)
''' + code
        code = code.replace('callbacks=[keras.callbacks.EarlyStopping', 'callbacks=[Reporte(), keras.callbacks.EarlyStopping')
        code = code.replace('epochs=epocas, batch_size=32, shuffle=False, verbose=0)', 'epochs=epocas, batch_size=32, shuffle=False, verbose=0, callbacks=[Reporte()])')
    print(f"Capítulo 9 · celda {i}", flush=True)
    exec(compile(code, f'capitulo9-celda-{i}', 'exec'), scope)

source = work / 'resultados_capitulo9' / 'orbita_modelo'
contract_path = source / 'contrato_modelo.json'
contract = json.loads(contract_path.read_text())
contract['origen'] += ' · reentrenado en macOS'
contract['umbral'] = scope['elegido']
contract_path.write_text(json.dumps(contract,ensure_ascii=False,indent=2))
sys.path.insert(0, str(root / 'bridge'))
from academic_model import AcademicModel
exported = AcademicModel(source)
returns = scope['X'][scope['indices']['VA'][0]]
prediction = exported.predict(returns, 0, 0)
expected = float(scope['pred_va'][0])
assert abs(prediction - expected) < 1e-6, (prediction, expected)
final = root / 'bridge' / '.runtime' / 'modelo-capitulo9'
shutil.copy2(source.parent / "errores_VA.csv", source / "errores_VA.csv")
shutil.copytree(source, final, dirs_exist_ok=True)
shutil.make_archive(str(work / 'orbita_modelo_capitulo9'), 'zip', source)
print(f"Exportación verificada: {contract['epocas_entrenadas']} épocas; pronóstico {prediction:.8g} coincide con {expected:.8g}.", flush=True)
