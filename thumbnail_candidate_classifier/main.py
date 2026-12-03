"""Train, evaluate, and export a binary thumbnail classifier."""
from __future__ import annotations

import argparse
import json
import random
from pathlib import Path

import torch
from PIL import Image, ImageOps
from torch import nn
from torch.utils.data import DataLoader, Dataset
from torchvision import models, transforms

ROOT = Path(__file__).resolve().parent
EXTENSIONS = {'.jpg', '.jpeg', '.png', '.heic', '.heif', '.tif', '.tiff', '.bmp', '.webp'}
SIZE = 224
MEAN = (0.485, 0.456, 0.406)
STD = (0.229, 0.224, 0.225)


class Images(Dataset):
    def __init__(self, items, training=False):
        self.items = items
        self.transform = transforms.Compose([
            transforms.Resize((SIZE, SIZE)),
            *([transforms.RandomHorizontalFlip()] if training else []),
            transforms.ToTensor(),
            transforms.Normalize(MEAN, STD),
        ])

    def __len__(self):
        return len(self.items)

    def __getitem__(self, index):
        path, label = self.items[index]
        with Image.open(path) as source:
            image = ImageOps.exif_transpose(source).convert('RGB')
        return self.transform(image), torch.tensor(label, dtype=torch.float32)


def collect(data):
    items = []
    for name, label in [('negative', 0), ('positive', 1)]:
        folder = data / name
        if not folder.is_dir():
            raise SystemExit(f'Missing class folder: {folder}')
        items.extend((p, label) for p in folder.iterdir() if p.suffix.lower() in EXTENSIONS)
    if len({label for _, label in items}) != 2:
        raise SystemExit('Both classes must contain images')
    return items


def split(items, seed):
    rng = random.Random(seed)
    parts = [[], [], []]
    for label in (0, 1):
        group = [item for item in items if item[1] == label]
        rng.shuffle(group)
        n = len(group)
        a, b = round(n * .8), round(n * .9)
        for part, segment in zip(parts, (group[:a], group[a:b], group[b:])):
            part.extend(segment)
    return parts


def model(pretrained):
    weights = models.MobileNet_V3_Small_Weights.DEFAULT if pretrained else None
    net = models.mobilenet_v3_small(weights=weights)
    net.classifier[3] = nn.Linear(net.classifier[3].in_features, 1)
    return net


def device():
    return torch.device('mps' if torch.backends.mps.is_available() else 'cpu')


def scores(net, loader, compute):
    net.eval()
    probabilities, labels = [], []
    with torch.no_grad():
        for images, targets in loader:
            probabilities.extend(torch.sigmoid(net(images.to(compute))).cpu().flatten().tolist())
            labels.extend(targets.tolist())
    return probabilities, labels


def metrics(probabilities, labels, threshold):
    tp = fp = fn = tn = 0
    for probability, label in zip(probabilities, labels):
        predicted = probability >= threshold
        if predicted and label: tp += 1
        elif predicted: fp += 1
        elif label: fn += 1
        else: tn += 1
    precision = tp / (tp + fp) if tp + fp else 0
    recall = tp / (tp + fn) if tp + fn else 0
    return dict(threshold=threshold, precision=precision, recall=recall,
                f1=2 * precision * recall / (precision + recall) if precision + recall else 0,
                tp=tp, fp=fp, fn=fn, tn=tn)


def train(args):
    torch.manual_seed(args.seed)
    training, validation, test = split(collect(args.data), args.seed)
    print('Split sizes:', len(training), len(validation), len(test))
    train_loader = DataLoader(Images(training, True), batch_size=args.batch_size, shuffle=True, num_workers=0)
    val_loader = DataLoader(Images(validation), batch_size=args.batch_size, num_workers=0)
    test_loader = DataLoader(Images(test), batch_size=args.batch_size, num_workers=0)
    compute = device()
    net = model(True).to(compute)
    for parameter in net.features.parameters():
        parameter.requires_grad = False
    optimizer = torch.optim.AdamW((p for p in net.parameters() if p.requires_grad), lr=args.lr)
    loss_fn = nn.BCEWithLogitsLoss()
    args.output.mkdir(parents=True, exist_ok=True)
    best = -1.0
    for epoch in range(args.epochs):
        net.train()
        total = 0.0
        for images, labels in train_loader:
            images, labels = images.to(compute), labels.to(compute)
            optimizer.zero_grad()
            loss = loss_fn(net(images).flatten(), labels)
            loss.backward()
            optimizer.step()
            total += loss.item() * len(labels)
        probabilities, labels = scores(net, val_loader, compute)
        result = metrics(probabilities, labels, .5)
        print(f'Epoch {epoch + 1}: loss={total / len(training):.4f} validation={result}')
        if result['f1'] > best:
            best = result['f1']
            torch.save(net.cpu().state_dict(), args.output / 'best.pt')
            net.to(compute)
    net.load_state_dict(torch.load(args.output / 'best.pt', map_location=compute, weights_only=True))
    probabilities, labels = scores(net, val_loader, compute)
    threshold = max((metrics(probabilities, labels, t) for t in [x / 100 for x in range(5, 96, 5)]),
                    key=lambda m: m['f1'])['threshold']
    probabilities, labels = scores(net, test_loader, compute)
    report = dict(validation_threshold=threshold, test=metrics(probabilities, labels, threshold),
                  split=dict(train=len(training), validation=len(validation), test=len(test)), seed=args.seed)
    (args.output / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report, indent=2))


def export(args):
    import coremltools as ct
    net = model(False)
    net.load_state_dict(torch.load(args.checkpoint, map_location='cpu', weights_only=True))
    net.eval()
    class CoreMLInput(nn.Module):
        def __init__(self, classifier):
            super().__init__()
            self.classifier = classifier
            self.register_buffer('mean', torch.tensor(MEAN).view(1, 3, 1, 1))
            self.register_buffer('std', torch.tensor(STD).view(1, 3, 1, 1))

        def forward(self, image):
            return self.classifier((image - self.mean) / self.std)

    traced = torch.jit.trace(CoreMLInput(net).eval(), torch.zeros(1, 3, SIZE, SIZE))
    converted = ct.convert(traced, convert_to='mlprogram',
        inputs=[ct.ImageType(name='image', shape=(1, 3, SIZE, SIZE), scale=1 / 255,
                             color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name='logit')],
        minimum_deployment_target=ct.target.macOS13,
        compute_precision=ct.precision.FLOAT16)
    converted.short_description = 'Binary thumbnail candidate classifier; output is a logit.'
    converted.save(str(args.output))
    print(f'Saved {args.output}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    training = sub.add_parser('train')
    training.add_argument('--data', type=Path, default=ROOT / 'data')
    training.add_argument('--output', type=Path, default=ROOT / 'runs' / 'baseline')
    training.add_argument('--epochs', type=int, default=10)
    training.add_argument('--batch-size', type=int, default=32)
    training.add_argument('--lr', type=float, default=1e-3)
    training.add_argument('--seed', type=int, default=42)
    exporting = sub.add_parser('export')
    exporting.add_argument('--checkpoint', type=Path, default=ROOT / 'runs' / 'baseline' / 'best.pt')
    exporting.add_argument('--output', type=Path, default=ROOT / 'runs' / 'baseline' / 'ThumbnailClassifier.mlpackage')
    args = parser.parse_args()
    if args.command == 'train': train(args)
    else: export(args)


if __name__ == '__main__':
    main()
